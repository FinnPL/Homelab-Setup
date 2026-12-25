#!/usr/bin/env python3
"""Checks inventory/*.json numbering.

"""

import base64
import ipaddress
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
errors = []


def fail(where, message):
    errors.append(f"{where}: {message}")


def load(name):
    data = json.loads((ROOT / name).read_text())
    return data["inventory"][name.removesuffix(".json")]


def net(where, value, version, length=None):
    try:
        n = ipaddress.ip_network(value)
    except ValueError as e:
        return fail(where, f"{value!r} is not a network ({e})")
    if n.version != version:
        return fail(where, f"{value} is not IPv{version}")
    if length is not None and n.prefixlen != length:
        return fail(where, f"{value} is not a /{length}")
    return n


def addr(where, value, version):
    try:
        a = ipaddress.ip_address(value)
    except ValueError as e:
        return fail(where, f"{value!r} is not an address ({e})")
    if a.version != version:
        return fail(where, f"{value} is not IPv{version}")
    return a


def iface(where, value, version):
    """An interface address with its prefix length, as networkd takes it."""
    if "/" not in str(value):
        return fail(where, f"{value!r} needs a prefix length")
    try:
        i = ipaddress.ip_interface(value)
    except ValueError as e:
        return fail(where, f"{value!r} is not an interface address ({e})")
    if i.version != version:
        return fail(where, f"{value} is not IPv{version}")
    if i.ip == i.network.network_address and i.network.prefixlen < (31 if version == 4 else 127):
        fail(where, f"{value} is the network address")
    return i


# Each site's gateway, and the /64 its tunnels take in every edge's backbone block.
GATEWAYS = {"gw1-aah1": ("vieta", 0x1000), "gw1-fbg1": ("minerva", 0x1010)}


def check_fplnet(fp, vieta, minerva):
    sites = {"vieta": vieta, "minerva": minerva}
    p = fp["prefixes"]
    aggregate = net("prefixes.aggregate", p["aggregate"], 6, 44)
    edges = net("prefixes.edges", p["edges"], 6, 46)
    site_anycast = net("prefixes.siteAnycast", p["siteAnycast"], 6, 48)
    edge_anycast = net("prefixes.edgeAnycast", p["edgeAnycast"], 6, 48)
    vieta_prefix = net("vieta.prefix", vieta["prefix"], 6, 48)
    if None in (aggregate, edges, site_anycast, edge_anycast, vieta_prefix):
        return
    for name, n in [("edges", edges), ("siteAnycast", site_anycast), ("edgeAnycast", edge_anycast), ("vieta.prefix", vieta_prefix)]:
        if not n.subnet_of(aggregate):
            fail(f"prefixes.{name}", f"{n} is outside {aggregate}")
    a = addr("edgeAnycastAddress", fp["edgeAnycastAddress"], 6)
    if a and a not in edge_anycast:
        fail("edgeAnycastAddress", f"{a} is outside {edge_anycast}")
    ports = fp["exporterPorts"]
    if not all(isinstance(v, int) and 1024 <= v <= 65535 for v in ports.values()) or len(set(ports.values())) != len(ports):
        fail("exporterPorts", f"{ports} are not distinct unprivileged ports")

    routers = fp["routers"]
    seen = {}
    keys = {}
    for name, r in routers.items():
        w = f"routers.{name}"
        if not re.fullmatch(r"(er|gw)\d+-[a-z]{3}\d+", name):
            fail(w, "name is not <role><n>-<site><n> (er1-dus1, gw1-aah1)")
        edge = name.startswith("er")
        if not edge and name not in GATEWAYS:
            fail(w, "is no site's gateway")
            continue
        site = None if edge else GATEWAYS[name][0]

        own = set()
        loopback = addr(f"{w}.loopback", r["loopback"], 6)
        if edge:
            prefix = net(f"{w}.prefix", r.get("prefix"), 6, 48)
            if prefix and not prefix.subnet_of(edges):
                fail(f"{w}.prefix", f"{prefix} is outside {edges}")
        else:
            prefix = quiet(sites[site]["prefix"])
            if "prefix" in r:
                fail(f"{w}.prefix", "only edges own a /48")
        if loopback and prefix and loopback != prefix.network_address + 1:
            fail(f"{w}.loopback", f"{loopback} is not ::1 of {prefix}")
        # Each edge maps every IPv4 client into its own /96 when it translates a host's service to IPv6;
        # gw1 routes the replies back by it.
        if edge:
            siit = net(f"{w}.siit", r.get("siit"), 6, 96)
            if siit and prefix:
                backbone = ipaddress.ip_network((int(prefix.network_address) + (0x1000 << 64), 52))
                if not siit.subnet_of(prefix):
                    fail(f"{w}.siit", f"{siit} is outside {prefix}")
                elif siit.subnet_of(backbone) or (loopback and loopback in siit):
                    fail(f"{w}.siit", f"{siit} overlaps the backbone block or the loopback")
        elif "siit" in r:
            fail(f"{w}.siit", "only edges translate")
        if loopback:
            own.add(loopback)

        if edge:
            for k in ("city", "provider"):
                if not isinstance(r.get(k), str) or not r[k]:
                    fail(f"{w}.{k}", "every edge names its city and provider (homepage)")

        up = r["uplink"]
        if not re.fullmatch(r"[a-z][a-z0-9-]*", up.get("interface", "")):
            fail(f"{w}.uplink.interface", f"{up.get('interface')!r} is not an interface name")
        if "mac" in up and not re.fullmatch(r"([0-9a-f]{2}:){5}[0-9a-f]{2}", up["mac"]):
            fail(f"{w}.uplink.mac", f"{up['mac']!r} is not a lower-case MAC address")
        for family, version in [("v4", 4), ("v6", 6)]:
            if family not in up:
                if edge or family == "v4":
                    fail(f"{w}.uplink.{family}", "is missing")
                continue
            i = iface(f"{w}.uplink.{family}", up[family], version)
            if i:
                own.add(i.ip)
        for ifname, i in r["interfaces"].items():
            if ifname == up["interface"]:
                fail(f"{w}.interfaces.{ifname}", "is the uplink")
            if "mac" in i and not re.fullmatch(r"([0-9a-f]{2}:){5}[0-9a-f]{2}", i["mac"]):
                fail(f"{w}.interfaces.{ifname}.mac", f"{i['mac']!r} is not a lower-case MAC address")
            for family, version in [("v4", 4), ("v6", 6)]:
                if family in i:
                    x = iface(f"{w}.interfaces.{ifname}.{family}", i[family], version)
                    if x:
                        own.add(x.ip)

        # A site's gateway routes each VLAN's IPv6 /64 from ::1, on an interface named after the VLAN.
        if site:
            for ifname, i in r["interfaces"].items():
                v = sites[site]["vlans"].get(ifname)
                if v is None or "ipv6Network" not in v:
                    fail(f"{w}.interfaces.{ifname}", f"is no {site} VLAN with an ipv6Network")
                    continue
                try:
                    want = ipaddress.ip_interface((ipaddress.ip_network(v["ipv6Network"]).network_address + 1, 64))
                except ValueError:
                    continue
                if i.get("v6") != str(want):
                    fail(f"{w}.interfaces.{ifname}.v6", f"is not {want}")
                # Nothing else routes a VLAN that is only a Proxmox bridge.
                if "bridge" in v and i.get("v4") != f"{v['gateway']}/{v['network'].split('/')[1]}":
                    fail(f"{w}.interfaces.{ifname}.v4", f"is not {v['gateway']}, the gateway of {v['network']}")

        for a in own:
            if a in seen:
                fail(w, f"{a} is also an address of {seen[a]}")
            seen[a] = name

        key = r["wireguard"]
        try:
            if len(base64.b64decode(key, validate=True)) != 32:
                raise ValueError
        except ValueError:
            fail(f"{w}.wireguard", f"{key!r} is not a WireGuard public key")
        if key in keys:
            fail(f"{w}.wireguard", f"same key as {keys[key]}")
        keys[key] = name
        if "rosenpassKey" in r and not re.fullmatch(r"[0-9a-f]{64}", r["rosenpassKey"]):
            fail(f"{w}.rosenpassKey", f"{r['rosenpassKey']!r} is not the sha256 of a Rosenpass public key")

        try:
            ssh = ipaddress.ip_address(r["ssh"])
        except ValueError:
            ssh = fail(f"{w}.ssh", f"{r['ssh']!r} is not an address")
        if ssh and ssh not in own:
            fail(f"{w}.ssh", f"{ssh} is none of the router's addresses")
        dotted = name.replace("-", ".") + ".fplnet.net"
        principals = r["principals"]
        for want in [r["ssh"], name, dotted]:
            if want not in principals:
                fail(f"{w}.principals", f"missing {want}")
        for pr in principals:
            try:
                a = ipaddress.ip_address(pr)
            except ValueError:
                if pr not in (name, dotted):
                    fail(f"{w}.principals", f"{pr} is neither the router's name nor {dotted}")
                continue
            if a not in own:
                fail(f"{w}.principals", f"{pr} is none of the router's addresses")
        if len(set(principals)) != len(principals):
            fail(f"{w}.principals", "has duplicates")

    ports = {}
    for key, link in fp["links"].items():
        w = f"links.{key}"
        ends = key.split("/")
        if len(ends) != 2 or not all(e in routers for e in ends):
            fail(w, "key is not <router>/<router>")
            continue
        a, b = ends
        if not a.startswith("er"):
            fail(w, f"{a} owns no /48; the link's addresses come from the first router's")
            continue
        if sorted(link["addresses"]) != sorted(ends):
            fail(f"{w}.addresses", f"needs exactly {a} and {b}")
            continue
        port = link["port"]
        if not isinstance(port, int) or not 1024 <= port <= 65535:
            fail(f"{w}.port", f"{port!r} is not a port")
        for end in ends:
            if end.startswith("er"):
                if port in ports.get(end, {}):
                    fail(f"{w}.port", f"{end} already listens on {port} for {ports[end][port]}")
                ports.setdefault(end, {})[port] = key
        if "rosenpass" in link:
            if not isinstance(link["rosenpass"], bool):
                fail(f"{w}.rosenpass", "is true or false")
            elif link["rosenpass"]:
                for end in ends:
                    if "rosenpassKey" not in routers[end]:
                        fail(f"{w}.rosenpass", f"{end} has no rosenpassKey")
        if b.startswith("gw"):
            gport = link.get("gatewayPort")
            if not isinstance(gport, int) or not 1024 <= gport <= 65535:
                fail(f"{w}.gatewayPort", f"{gport!r} is not a port")
            elif gport in ports.get(b, {}):
                fail(f"{w}.gatewayPort", f"{b} already listens on {gport} for {ports[b][gport]}")
            else:
                ports.setdefault(b, {})[gport] = key
        elif "gatewayPort" in link:
            fail(f"{w}.gatewayPort", "only a link to a gateway has one")
        prefix = ipaddress.ip_network(routers[a]["prefix"])
        # :1000::/52 of the owning edge's /48
        backbone = ipaddress.ip_network((int(prefix.network_address) + (0x1000 << 64), 52))
        x, y = addr(f"{w}.addresses.{a}", link["addresses"][a], 6), addr(f"{w}.addresses.{b}", link["addresses"][b], 6)
        if not (x and y):
            continue
        n = ipaddress.ip_network((x, 64), strict=False)
        if x != n.network_address or y != x + 1:
            fail(w, f"{a} takes ::, {b} ::1 of one /64 (got {x}, {y})")
        if n.network_address not in backbone:
            fail(w, f"{n} is outside {a}'s backbone block {backbone}")
        reserved = {gw: ipaddress.ip_address(int(prefix.network_address) + (sub << 64)) for gw, (_, sub) in GATEWAYS.items()}
        if b.startswith("gw") and n.network_address != reserved[b]:
            fail(w, f"the link to {b} is {reserved[b]}/64")
        if b.startswith("er") and n.network_address in reserved.values():
            fail(w, f"{n} is a gateway link")
        for e, v in [(a, x), (b, y)]:
            if v in seen:
                fail(w, f"{v} is also an address of {seen[v]}")
            seen[v] = e

    # Every router runs Rosenpass on one port, next to its WireGuard ports.
    rp = fp["rosenpassPort"]
    if not isinstance(rp, int) or not 1024 <= rp <= 65535:
        fail("rosenpassPort", f"{rp!r} is not a port")
    for end, used in ports.items():
        if rp in used:
            fail("rosenpassPort", f"{end} already listens on {rp} for {used[rp]}")
    # Vieta's way out drops UDP whose source and destination port are equal (2026-12-10).
    gp = fp["rosenpassGatewayPort"]
    if not isinstance(gp, int) or not 1024 <= gp <= 65535 or gp == rp:
        fail("rosenpassGatewayPort", f"{gp!r} is not a port other than rosenpassPort")
    for end, used in ports.items():
        if end.startswith("gw") and gp in used:
            fail("rosenpassGatewayPort", f"{end} already listens on {gp} for {used[gp]}")

    pool = net("vieta.cluster.publicServicePool", vieta["cluster"]["publicServicePool"], 6, 64)
    minerva_pool = net("minerva.cluster.publicServicePool", minerva["cluster"]["publicServicePool"], 6, 64)
    host_udp = {}
    for name, s in fp["siteServices"].items():
        w = f"siteServices.{name}"
        a = addr(f"{w}.address", s["address"], 6)
        if "host" in s:
            h = vieta["hosts"].get(s["host"])
            if not name.endswith(".fplnet.net"):
                fail(w, "a host's service is named in fplnet.net")
            # The address belongs to the service, not to the host's link, so it stays when the host moves
            # (the NTP pool knows it); gw1 routes it to the host's address in its VLAN's /64.
            if h is None:
                fail(f"{w}.host", f"{s['host']!r} is not in vieta.hosts")
            elif "ipv6Network" not in vieta["vlans"].get(h.get("vlan", "athena"), {}):
                fail(f"{w}.host", f"{s['host']} sits in a VLAN without an ipv6Network")
            hsn = net("vieta.hostServiceNetwork", vieta["hostServiceNetwork"], 6, 64)
            if a and hsn and a not in hsn:
                fail(f"{w}.address", f"{a} is outside vieta.hostServiceNetwork {hsn}")
        else:
            if not name.endswith(".lippok.dev"):
                fail(w, "only lippok.dev names")
            pools = [p for p in (pool, minerva_pool) if p]
            if a and not (a in site_anycast or any(a in p for p in pools)):
                fail(f"{w}.address", f"{a} is in neither {site_anycast} nor a site's publicServicePool")
        tcp, udp = s.get("tcp", []), s.get("udp", [])
        if not tcp and not udp:
            fail(w, "needs tcp or udp ports")
        for proto, ports in (("tcp", tcp), ("udp", udp)):
            if not all(isinstance(t, int) and 0 < t < 65536 for t in ports):
                fail(f"{w}.{proto}", f"{ports!r} is not a list of ports")
        if "proxyPort" in s and not (isinstance(s["proxyPort"], int) and s["proxyPort"] not in tcp):
            fail(f"{w}.proxyPort", "must be a port not already in tcp")
        # The edges forward a host's UDP port on their own IPv4, so two hosts cannot share one,
        # and none may take a port the edge uses itself: HTTP/3 on 443, the backbone's WireGuard and Rosenpass.
        if "host" in s:
            edge_udp = {443, rp} | {link["port"] for link in fp["links"].values() if "port" in link}
            for port in udp:
                if port in edge_udp:
                    fail(f"{w}.udp", f"{port} is used by the edges themselves")
                if port in host_udp:
                    fail(f"{w}.udp", f"{port} is already forwarded to {host_udp[port]}")
                host_udp[port] = name

    # The NTP pool knows these addresses: a host service's IPv6 and the edges' IPv4 that translate it.
    ntp_v6 = {s["address"] for s in fp["siteServices"].values() if "host" in s and 123 in s.get("udp", [])}
    edge_v4 = {r["uplink"]["v4"].split("/")[0] for n, r in fp["routers"].items() if n.startswith("er")} if ntp_v6 else set()
    for p in fp["ntpPool"]:
        if p not in ntp_v6 | edge_v4:
            fail("ntpPool", f"{p} is in the NTP pool but no longer serves NTP: pool addresses never change")


def check_ssh_principals(fp, vieta):
    # root stays the oci-edge role's principal, so a site principal never takes it
    seen = {}
    for site, data in [("fplnet", fp), ("vieta", vieta)]:
        p = data["sshPrincipal"]
        if not (isinstance(p, str) and re.fullmatch(r"[a-z][a-z0-9-]*", p)) or p == "root":
            fail(f"{site}.sshPrincipal", f"{p!r} is not a site principal")
        elif p in seen:
            fail(f"{site}.sshPrincipal", f"same principal as {seen[p]}")
        seen[p] = site


def check_vieta(vieta):
    # hostServiceNetwork is on no link: it holds the addresses of host services (ntp1), routed by gw1.
    hosts6 = net("vieta.hostServiceNetwork", vieta["hostServiceNetwork"], 6, 64)
    pods = net("vieta.cluster.podNetwork", vieta["cluster"]["podNetwork"], 6, 56)
    prefix = net("vieta.prefix", vieta["prefix"], 6, 48)
    pool = net("vieta.cluster.publicServicePool", vieta["cluster"]["publicServicePool"], 6, 64)
    for name, n in [("hostServiceNetwork", hosts6), ("cluster.podNetwork", pods), ("cluster.publicServicePool", pool)]:
        if n and prefix and not n.subnet_of(prefix):
            fail(f"vieta.{name}", f"{n} is outside {prefix}")

    addr("vieta.unifiController", vieta["unifiController"], 4)

    site = net("vieta.network", vieta["network"], 4)
    # Athena (management, every host's address) and services (the workloads), one VLAN each.
    nets, ids, used, lbs, v6nets = {}, {}, {}, {}, {}
    for name, v in vieta["vlans"].items():
        w = f"vieta.vlans.{name}"
        n = net(f"{w}.network", v["network"], 4)
        if site and n and not n.subnet_of(site):
            fail(f"{w}.network", f"{n} is outside {site}")
        for other, o in nets.items():
            if n and o and n.overlaps(o):
                fail(f"{w}.network", f"{n} overlaps vieta.vlans.{other}")
        vid = v["vlan"]
        if not (isinstance(vid, int) and 1 <= vid <= 4094):
            fail(f"{w}.vlan", f"{vid!r} is not a VLAN id")
        elif vid in ids:
            fail(f"{w}.vlan", f"same VLAN id as vieta.vlans.{ids[vid]}")
        ids[vid] = name
        gw = addr(f"{w}.gateway", v["gateway"], 4)
        if n and gw and gw not in n:
            fail(f"{w}.gateway", f"{gw} is outside {n}")
        nets[name] = n
        # Athena is IPv4 only; a VLAN with IPv6 carries ipv6Network, routed by gw1-aah1.
        if "ipv6Network" in v:
            v6 = net(f"{w}.ipv6Network", v["ipv6Network"], 6, 64)
            if v6 and prefix and not v6.subnet_of(prefix):
                fail(f"{w}.ipv6Network", f"{v6} is outside {prefix}")
            others = [("vieta.hostServiceNetwork", hosts6), ("vieta.cluster.podNetwork", pods), ("vieta.cluster.publicServicePool", pool)]
            others += [(f"vieta.vlans.{k}.ipv6Network", o) for k, o in v6nets.items()]
            for other, o in others:
                if v6 and o and v6.overlaps(o):
                    fail(f"{w}.ipv6Network", f"{v6} overlaps {other}")
            v6nets[name] = v6
        # One owner per fixed address in each VLAN.
        used[name] = {}
        claim(used[name], gw, f"{w}.gateway")
        # A VLAN may hold a Cilium LoadBalancer range
        lbs[name] = None
        if "loadBalancers" in v:
            lbs[name] = net(f"{w}.loadBalancers", v["loadBalancers"], 4)
            if n and lbs[name] and not lbs[name].subnet_of(n):
                fail(f"{w}.loadBalancers", f"{lbs[name]} is outside {n}")
        if ("loadBalancers" in v) != ("loadBalancerIPs" in v):
            fail(w, "loadBalancers and loadBalancerIPs come together")
        for lb, ip in v.get("loadBalancerIPs", {}).items():
            where = f"{w}.loadBalancerIPs.{lb}"
            a = addr(where, ip, 4)
            if a and lbs[name] and a not in lbs[name]:
                fail(where, f"{a} is outside {lbs[name]}")
            claim(used[name], a, where)

    network, services = nets["athena"], nets["services"]

    macs, names = {}, {}
    for name, h in vieta["hosts"].items():
        w = f"vieta.hosts.{name}"
        # A Talos node's key is its name in the fplnet.net zone (<key>.k8s.aah1), its v4 octet its v6 address.
        k8s = "k8sNode" in h
        if not re.fullmatch(r"[a-z]+\d+" if k8s else r"[a-z][a-z0-9-]*", name):
            fail(w, "a Talos node is <role><n> (cp1, pi1), another host a lower-case name")
        if k8s and not re.fullmatch(r"talos-[a-z0-9]{3}-[a-z0-9]{3}", h["k8sNode"]):
            fail(f"{w}.k8sNode", f"{h['k8sNode']!r} is not a Talos node name")
        # A host sits on Athena unless it names the VLAN it serves in (then it has no leg on Athena).
        if h.get("vaultSsh", True) is not True:
            fail(f"{w}.vaultSsh", "is true or left out")
        if k8s and "vaultSsh" in h:
            fail(f"{w}.vaultSsh", "Talos nodes have no SSH")
        vlan = h.get("vlan", "athena")
        if vlan not in nets:
            fail(f"{w}.vlan", f"{vlan!r} is not a vieta VLAN")
            vlan = "athena"
        home = nets[vlan]
        a = addr(f"{w}.ipv4", h["ipv4"], 4)
        if a and home and (a not in home or a in (home.network_address, home.broadcast_address)):
            fail(f"{w}.ipv4", f"{a} is not a host address in {home}")
        if a and lbs[vlan] and a in lbs[vlan]:
            fail(f"{w}.ipv4", f"{a} is in the LoadBalancer range {lbs[vlan]}")
        claim(used[vlan], a, w)
        if vlan != "athena" and "services" in h:
            fail(f"{w}.services", "only a host on Athena has a services leg")
        # A host's leg in the services VLAN keeps the last octet of its Athena address.
        if "services" in h:
            sa = addr(f"{w}.services", h["services"], 4)
            if sa and services and (sa not in services or sa in (services.network_address, services.broadcast_address)):
                fail(f"{w}.services", f"{sa} is not a host address in {services}")
            elif sa and a and sa.packed[3] != a.packed[3]:
                fail(f"{w}.services", f"{sa} does not end in the last octet of {a}")
            elif sa and lbs["services"] and sa in lbs["services"]:
                fail(f"{w}.services", f"{sa} is in the LoadBalancer range {lbs['services']}")
            claim(used["services"], sa, f"{w}.services")
        # A VM's services leg is a second NIC with its own MAC; a Pi's is a VLAN on its only one.
        if "servicesMac" in h and "services" not in h:
            fail(f"{w}.servicesMac", "a services MAC without a services address")
        for key in ("mac", "servicesMac"):
            if key not in h:
                continue
            mac = h[key]
            if not re.fullmatch(r"([0-9a-f]{2}:){5}[0-9a-f]{2}", mac):
                fail(f"{w}.{key}", f"{mac!r} is not a lower-case MAC address")
            elif mac in macs:
                fail(f"{w}.{key}", f"same MAC as {macs[mac]}")
            macs[mac] = f"{w}.{key}"
        dns = h["dns"]
        if not re.fullmatch(r"[a-z0-9-]+\.athena", dns):
            fail(f"{w}.dns", f"{dns!r} is not a <name>.athena name")
        elif dns in names:
            fail(f"{w}.dns", f"same name as {names[dns]}")
        names[dns] = w
    return network, used["athena"]


def claim(used, a, where):
    """One owner per fixed address on a LAN."""
    if not a:
        return
    if a in used:
        fail(where, f"{a} is also {used[a]}")
    used[a] = where


def check_lan(network, used, fp):
    """Other sites' fixed addresses on Vieta's Athena LAN: gw1-aah1."""
    if not network:
        return
    # Malformed values were reported by the per-site checks already.
    try:
        for name, r in fp["routers"].items():
            i = ipaddress.ip_interface(r["uplink"]["v4"])
            if i.ip in network:
                if i.network != network:
                    fail(f"routers.{name}.uplink.v4", f"{i} is not on {network}")
                claim(used, i.ip, f"routers.{name}.uplink.v4")
    except ValueError:
        pass


def check_minerva(m, vieta, fp):
    prefix = quiet(m["prefix"])
    site = net("minerva.network", m["network"], 4)
    other = quiet(vieta["network"])
    if site and other and site.overlaps(other):
        fail("minerva.network", f"{site} overlaps vieta.network {other}")
    addr("minerva.unifiController", m["unifiController"], 4)
    addr("minerva.fritzbox", m["fritzbox"], 4)

    # Athena is a UniFi VLAN; services lives only on a Proxmox bridge without a port, routed by gw1-fbg1.
    nets, used, lbs = {}, {}, {}
    for name, v in m["vlans"].items():
        w = f"minerva.vlans.{name}"
        n = net(f"{w}.network", v["network"], 4)
        if site and n and not n.subnet_of(site):
            fail(f"{w}.network", f"{n} is outside {site}")
        for other, o in nets.items():
            if n and o and n.overlaps(o):
                fail(f"{w}.network", f"{n} overlaps minerva.vlans.{other}")
        if ("vlan" in v) == ("bridge" in v):
            fail(w, "either a UniFi VLAN id (vlan) or a Proxmox bridge (bridge)")
        if "vlan" in v and not (isinstance(v["vlan"], int) and 1 <= v["vlan"] <= 4094):
            fail(f"{w}.vlan", f"{v['vlan']!r} is not a VLAN id")
        gw = addr(f"{w}.gateway", v["gateway"], 4)
        if n and gw and gw not in n:
            fail(f"{w}.gateway", f"{gw} is outside {n}")
        if "ipv6Network" in v:
            v6 = net(f"{w}.ipv6Network", v["ipv6Network"], 6, 64)
            if v6 and prefix and not v6.subnet_of(prefix):
                fail(f"{w}.ipv6Network", f"{v6} is outside {prefix}")
        lbs[name] = None
        if "loadBalancers" in v:
            lbs[name] = net(f"{w}.loadBalancers", v["loadBalancers"], 4)
            if n and lbs[name] and not lbs[name].subnet_of(n):
                fail(f"{w}.loadBalancers", f"{lbs[name]} is outside {n}")
        if ("loadBalancers" in v) != ("loadBalancerIPs" in v):
            fail(w, "loadBalancers and loadBalancerIPs come together")
        nets[name] = n
        used[name] = {}
        claim(used[name], gw, f"{w}.gateway")
        for lb, ip in v.get("loadBalancerIPs", {}).items():
            where = f"{w}.loadBalancerIPs.{lb}"
            a = addr(where, ip, 4)
            if a and lbs[name] and a not in lbs[name]:
                fail(where, f"{a} is outside {lbs[name]}")
            claim(used[name], a, where)

    # Every host sits on Athena, the Talos nodes also on services.
    athena, macs, names = nets["athena"], {}, {}
    for name, h in m["hosts"].items():
        w = f"minerva.hosts.{name}"
        if not re.fullmatch(r"[a-z][a-z0-9-]*", name):
            fail(w, "not a lower-case name")
        a = addr(f"{w}.ipv4", h["ipv4"], 4)
        if a and athena and (a not in athena or a in (athena.network_address, athena.broadcast_address)):
            fail(f"{w}.ipv4", f"{a} is not a host address in {athena}")
        claim(used["athena"], a, w)
        if "services" in h:
            s, node_net, lb = addr(f"{w}.services", h["services"], 4), nets["services"], lbs["services"]
            if s and node_net and (s not in node_net or (lb and s in lb)):
                fail(f"{w}.services", f"{s} is not a node address in {node_net}")
            if a and s and a.packed[3] != s.packed[3]:
                fail(f"{w}.services", f"{s} and {a} differ in the last octet")
            claim(used["services"], s, f"{w}.services")
        for k in ("mac", "servicesMac"):
            if k not in h:
                continue
            if not re.fullmatch(r"([0-9a-f]{2}:){5}[0-9a-f]{2}", h[k]):
                fail(f"{w}.{k}", f"{h[k]!r} is not a lower-case MAC address")
            elif h[k] in macs:
                fail(f"{w}.{k}", f"same MAC as {macs[h[k]]}")
            macs[h[k]] = f"{w}.{k}"
        dns = h["dns"]
        if not re.fullmatch(r"[a-z0-9-]+\.athena", dns):
            fail(f"{w}.dns", f"{dns!r} is not a <name>.athena name")
        elif dns in names:
            fail(f"{w}.dns", f"same name as {names[dns]}")
        names[dns] = w

    # Terraform creates the gateway from hosts, NixOS configures it from the routers.
    h, r = m["hosts"]["gw1-fbg1"], fp["routers"]["gw1-fbg1"]
    want = (r["uplink"]["v4"].split("/")[0], r["uplink"]["mac"], r["interfaces"]["services"]["mac"])
    if (h["ipv4"], h.get("mac"), h.get("servicesMac")) != want:
        fail("minerva.hosts.gw1-fbg1", f"differs from routers.gw1-fbg1: {', '.join(want)}")


def quiet(v):
    try:
        return ipaddress.ip_network(v)
    except ValueError:
        return None


def check_prefixes(fp, vieta, m):
    """No two of our blocks overlap; the rest of each block's shape is checked with its site."""
    p = fp["prefixes"]
    aggregate = quiet(p["aggregate"])
    minerva = net("minerva.prefix", m["prefix"], 6, 48)
    if minerva and aggregate and not minerva.subnet_of(aggregate):
        fail("minerva.prefix", f"{minerva} is outside {aggregate}")
    blocks = [(f"prefixes.{k}", quiet(p[k])) for k in ("edges", "edgeAnycast", "siteAnycast")]
    blocks += [("vieta.prefix", quiet(vieta["prefix"])), ("minerva.prefix", minerva)]
    blocks = [(k, b) for k, b in blocks if b]
    for i, (k, b) in enumerate(blocks):
        for k2, b2 in blocks[i + 1:]:
            if b.overlaps(b2):
                fail(k, f"{b} overlaps {k2} {b2}")


def check_cluster(site, data):
    """A site's Talos cluster, as access/ (homelab login) reads it."""
    c = data.get("cluster")
    if c is None:
        return
    w = f"{site}.cluster"
    asn = c.get("asn")
    if not isinstance(asn, int) or not 4200000000 <= asn <= 4294967294:
        fail(f"{w}.asn", f"{asn} is not a private 32-bit ASN")
    host = data.get("hosts", {}).get(c.get("controlplane"))
    if host is None:
        fail(f"{w}.controlplane", f"{c.get('controlplane')!r} is not a host of {site}")
    elif not host.get("k8sNode"):
        fail(f"{w}.controlplane", "is not a Talos node (k8sNode)")
    pki = c.get("pki", {})
    for api in ("k8s", "talos"):
        if not re.fullmatch(r"pki-[a-z0-9-]+", str(pki.get(api, ""))):
            fail(f"{w}.pki.{api}", "names a Vault PKI mount like pki-...")
        ca = ROOT / "trust" / f"{site}-{api}-ca.crt"
        if not ca.is_file() or not ca.read_text().startswith("-----BEGIN CERTIFICATE-----"):
            fail(w, f"needs the {api} CA as PEM in inventory/trust/{ca.name}")
    mounts = [pki.get(api) for api in ("k8s", "talos")]
    if len(set(mounts)) != len(mounts):
        fail(f"{w}.pki", "k8s and talos need their own mounts")


def check_monitoring(sites):
    """prometheus and loki: the Talos node a service runs on and the NodePort the other sites read it by."""
    for site, data in sites.items():
        ports = {}
        for svc in ("prometheus", "loki"):
            s = data.get(svc)
            if s is None:
                continue
            w = f"{site}.{svc}"
            host = data.get("hosts", {}).get(s.get("host"))
            if host is None or not host.get("k8sNode"):
                fail(f"{w}.host", f"{s.get('host')!r} is not a Talos node of {site}")
            if "nodePort" in s:
                port = s["nodePort"]
                if not isinstance(port, int) or not 30000 <= port <= 32767:
                    fail(f"{w}.nodePort", f"{port} is outside the NodePort range 30000-32767")
                elif port in ports:
                    fail(f"{w}.nodePort", f"{port} is also {ports[port]}'s")
                ports[port] = svc


def main():
    try:
        fp, vieta, minerva = load("fplnet.json"), load("vieta.json"), load("minerva.json")
        network, used = check_vieta(vieta)
        check_fplnet(fp, vieta, minerva)
        check_ssh_principals(fp, vieta)
        check_minerva(minerva, vieta, fp)
        check_prefixes(fp, vieta, minerva)
        check_lan(network, used, fp)
        for site, data in (("vieta", vieta), ("minerva", minerva)):
            check_cluster(site, data)
        check_monitoring({"vieta": vieta, "minerva": minerva})
    except (KeyError, TypeError, AttributeError, json.JSONDecodeError) as e:
        fail("inventory", f"malformed: {type(e).__name__} {e}")
    for e in errors:
        print(e, file=sys.stderr)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
