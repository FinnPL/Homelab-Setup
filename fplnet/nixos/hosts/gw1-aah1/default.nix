# Vieta's FPLNET gateway: unprivileged LXC on the NUC
{
  inventory,
  lib,
  modulesPath,
  ...
}: let
  inherit (inventory) fplnet vieta;
  host = fplnet.routers.gw1-aah1;
  services = inventory.siteServicesAt "vieta";
  pairs = address: ports: map (port: "${address} . ${toString port}") ports;
  siteServices = lib.concatLists (lib.mapAttrsToList (_: s: pairs s.address (s.tcp or [])) services);
  siteUdp = lib.concatLists (lib.mapAttrsToList (_: s: pairs s.address (s.udp or [])) services);
  set = lib.concatStringsSep ", ";
  hostRoutes = lib.mapAttrsToList (_: s: {
    Destination = "${s.address}/128";
    Gateway = "${lib.removeSuffix "/64" vieta.vlans.services.ipv6Network}${lib.last (lib.splitString "." vieta.hosts.${s.host}.ipv4)}";
  }) (lib.filterAttrs (_: s: (vieta.hosts.${s.host or ""}.vlan or "") == "services") services);
  proxyPorts = lib.mapAttrsToList (_: s: "${s.address} . ${toString s.proxyPort}") (lib.filterAttrs (_: s: s ? proxyPort) services);
in {
  imports = [
    "${modulesPath}/virtualisation/proxmox-lxc.nix"
    ../../modules/base.nix
    ../../modules/gateway-backbone.nix
    ../../modules/gateway-bgp.nix
    ../../modules/rosenpass.nix
    ../../modules/site-link.nix
  ];

  fplnet.site = "vieta";

  proxmoxLXC = {
    manageNetwork = true;
    manageHostName = true;
  };

  networking = {
    hostName = "gw1-aah1";
    useHostResolvConf = false;

    # Inbound to the cluster (services VLAN): replies, ICMPv6 and the site services. SSH from Athena only.
    firewall = {
      allowedTCPPorts = lib.mkForce [];
      interfaces.${host.uplink.interface}.allowedTCPPorts = [22];
      filterForward = true;
      extraForwardRules =
        ''
          iifname "services" oifname "wg-er1-*" ip6 saddr { ${vieta.vlans.services.ipv6Network}, ${vieta.cluster.podNetwork} } accept
        ''
        + lib.optionalString (siteServices != []) ''
          iifname "wg-er1-*" oifname "services" ip6 daddr . tcp dport { ${lib.concatStringsSep ", " siteServices} } accept
        ''
        + lib.optionalString (proxyPorts != []) ''
          iifname "wg-er1-*" oifname "services" ip6 saddr ${fplnet.prefixes.edges} ip6 daddr . tcp dport { ${lib.concatStringsSep ", " proxyPorts} } accept
        ''
        + lib.optionalString (siteUdp != []) ''
          iifname "wg-er1-*" oifname "services" ip6 daddr . udp dport { ${set siteUdp} } accept
        '';
    };

    # Tunnel MTU 1420 minus 60 bytes of IPv6 and TCP headers.
    nftables.tables.mss-clamp = {
      family = "ip6";
      content = ''
        chain forward {
          type filter hook forward priority mangle; policy accept;
          iifname "wg-er1-*" tcp flags syn / syn,rst tcp option maxseg size > 1360 tcp option maxseg size set 1360
          oifname "wg-er1-*" tcp flags syn / syn,rst tcp option maxseg size > 1360 tcp option maxseg size set 1360
        }
      '';
    };
  };

  services.openssh.startWhenNeeded = false;

  # Prometheus scrapes from the cluster.
  fplnet.monitoring.extraInterfaces = ["services"];

  zramSwap.enable = lib.mkForce false;

  # Athena (management) is IPv4 only
  systemd.network.networks."10-lan" = {
    matchConfig.MACAddress = host.uplink.mac;
    address = [host.uplink.v4];
    routes = [{Gateway = vieta.vlans.athena.gateway;}];
    networkConfig = {
      IPv6AcceptRA = false;
      LinkLocalAddressing = "no";
    };
  };

  # IPv6 router for the services VLAN
  systemd.network.networks."10-services" = {
    matchConfig.MACAddress = host.interfaces.services.mac;
    address = [host.interfaces.services.v6];
    routes = hostRoutes;
    networkConfig = {
      IPv6AcceptRA = false;
      LinkLocalAddressing = "ipv6";
    };
  };
}
