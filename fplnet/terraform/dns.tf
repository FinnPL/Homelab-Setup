# Forward-confirmed rDNS: every name gets an AAAA, and a PTR when its address is in our /44.
locals {
  inventory = jsondecode(file("${path.module}/../../inventory/fplnet.json")).inventory.fplnet
  vieta     = jsondecode(file("${path.module}/../../inventory/vieta.json")).inventory.vieta
  routers   = local.inventory.routers
  links     = local.inventory.links

  # Interface addresses in the inventory carry their prefix length, split off here.
  hosts = {
    "er1.ams1"             = local.routers["er1-ams1"].loopback
    "er1.dus1"             = local.routers["er1-dus1"].loopback
    "er1.fra1"             = local.routers["er1-fra1"].loopback
    "gw1.aah1"             = local.routers["gw1-aah1"].loopback
    "services.gw1.aah1"    = split("/", local.routers["gw1-aah1"].interfaces.services.v6)[0]
    "gw1.fbg1"             = local.routers["gw1-fbg1"].loopback
    "services.gw1.fbg1"    = split("/", local.routers["gw1-fbg1"].interfaces.services.v6)[0]
    "ens18.er1.ams1"       = split("/", local.routers["er1-ams1"].uplink.v6)[0]
    "interix.er1.ams1"     = split("/", local.routers["er1-ams1"].interfaces.interix.v6)[0]
    "ens18.er1.dus1"       = split("/", local.routers["er1-dus1"].uplink.v6)[0]
    "enp1s0.er1.fra1"      = split("/", local.routers["er1-fra1"].uplink.v6)[0]
    "wg-er1-ams1.er1.dus1" = local.links["er1-dus1/er1-ams1"].addresses["er1-dus1"]
    "wg-er1-dus1.er1.ams1" = local.links["er1-dus1/er1-ams1"].addresses["er1-ams1"]
    "wg-gw1-aah1.er1.dus1" = local.links["er1-dus1/gw1-aah1"].addresses["er1-dus1"]
    "wg-er1-dus1.gw1.aah1" = local.links["er1-dus1/gw1-aah1"].addresses["gw1-aah1"]
    "wg-gw1-aah1.er1.ams1" = local.links["er1-ams1/gw1-aah1"].addresses["er1-ams1"]
    "wg-er1-ams1.gw1.aah1" = local.links["er1-ams1/gw1-aah1"].addresses["gw1-aah1"]
    "wg-er1-fra1.er1.dus1" = local.links["er1-dus1/er1-fra1"].addresses["er1-dus1"]
    "wg-er1-dus1.er1.fra1" = local.links["er1-dus1/er1-fra1"].addresses["er1-fra1"]
    "wg-er1-fra1.er1.ams1" = local.links["er1-ams1/er1-fra1"].addresses["er1-ams1"]
    "wg-er1-ams1.er1.fra1" = local.links["er1-ams1/er1-fra1"].addresses["er1-fra1"]
    "wg-gw1-aah1.er1.fra1" = local.links["er1-fra1/gw1-aah1"].addresses["er1-fra1"]
    "wg-er1-fra1.gw1.aah1" = local.links["er1-fra1/gw1-aah1"].addresses["gw1-aah1"]
    "wg-gw1-fbg1.er1.dus1" = local.links["er1-dus1/gw1-fbg1"].addresses["er1-dus1"]
    "wg-er1-dus1.gw1.fbg1" = local.links["er1-dus1/gw1-fbg1"].addresses["gw1-fbg1"]
    "wg-gw1-fbg1.er1.ams1" = local.links["er1-ams1/gw1-fbg1"].addresses["er1-ams1"]
    "wg-er1-ams1.gw1.fbg1" = local.links["er1-ams1/gw1-fbg1"].addresses["gw1-fbg1"]
    "wg-gw1-fbg1.er1.fra1" = local.links["er1-fra1/gw1-fbg1"].addresses["er1-fra1"]
    "wg-er1-fra1.gw1.fbg1" = local.links["er1-fra1/gw1-fbg1"].addresses["gw1-fbg1"]
    "wg-r64-fra4.er1.dus1" = split("/", local.routers["er1-dus1"].interfaces["wg-r64-fra4"].v6)[0]
  }

  # Talos nodes by role, at <services VLAN /64>::<last v4 octet>; gw1-aah1's BGP sessions read the same list.
  k8s_nodes = {
    for name, h in local.vieta.hosts :
    "${name}.k8s.aah1" => "${trimsuffix(local.vieta.vlans.services.ipv6Network, "/64")}${split(".", h.ipv4)[3]}" if can(h.k8sNode)
  }

  names = merge(local.hosts, local.k8s_nodes)

  # The PTR of these lives with the provider, set in its panel.
  hosts_v4 = {
    "ens18.er1.ams1"   = split("/", local.routers["er1-ams1"].uplink.v4)[0]
    "interix.er1.ams1" = split("/", local.routers["er1-ams1"].interfaces.interix.v4)[0]
    "ens18.er1.dus1"   = split("/", local.routers["er1-dus1"].uplink.v4)[0]
    "enp1s0.er1.fra1"  = split("/", local.routers["er1-fra1"].uplink.v4)[0]
  }

  # Site services keep their lippok.dev names and 03-services writes the matching AAAA.
  site_services = { for name, s in local.inventory.siteServices : name => s.address }

  ptr_targets = merge(
    { for name in keys(local.names) : name => "${name}.fplnet.net" },
    { "@" = "fplnet.net" },
    { for name in keys(local.site_services) : name => name },
  )

  reverse_zone = "9.f.0.1.4.6.b.c.0.a.2.ip6.arpa"

  # Expand "::" to the full 32 nibbles, reversed and dotted as in ip6.arpa.
  # "@" is the apex, fplnet.net itself.
  ptr_names = {
    for name, addr in merge(local.names, { "@" = local.web_v6 }, local.site_services) : name => "${join(".", reverse(split("", join("", [
      for g in concat(
        compact(split(":", split("::", addr)[0])),
        [for _ in range(8 - length(compact(split(":", addr)))) : "0"],
        compact(split(":", try(split("::", addr)[1], ""))),
      ) : substr("000${g}", length(g) - 1, 4)
    ]))))}.ip6.arpa"
  }
}

data "cloudflare_zone" "forward" {
  filter = {
    name = "fplnet.net"
  }
}

data "cloudflare_zone" "reverse" {
  filter = {
    name = local.reverse_zone
  }
}

resource "cloudflare_dns_record" "aaaa" {
  for_each = local.names

  zone_id = data.cloudflare_zone.forward.id
  name    = "${each.key}.fplnet.net"
  type    = "AAAA"
  ttl     = 3600
  content = each.value
  proxied = false
}

resource "cloudflare_dns_record" "a" {
  for_each = local.hosts_v4

  zone_id = data.cloudflare_zone.forward.id
  name    = "${each.key}.fplnet.net"
  type    = "A"
  ttl     = 3600
  content = each.value
  proxied = false
}

resource "cloudflare_dns_record" "ptr" {
  for_each = {
    for name, ptr in local.ptr_names : name => ptr
    if endswith(ptr, ".${local.reverse_zone}")
  }

  zone_id = data.cloudflare_zone.reverse.id
  name    = each.value
  type    = "PTR"
  ttl     = 3600
  content = local.ptr_targets[each.key]
}

# Names the edges answer, no own IPv4: AAAA as given, one A per edge's provider address.
locals {
  web_v6 = local.inventory.edgeAnycastAddress

  # Each edge's uplink name in hosts_v4
  edge_uplinks = {
    "er1.ams1" = "ens18.er1.ams1"
    "er1.dus1" = "ens18.er1.dus1"
    "er1.fra1" = "enp1s0.er1.fra1"
  }
  web_v4 = { for edge, uplink in local.edge_uplinks : uplink => local.hosts_v4[uplink] }

  web_names = merge(
    {
      "fplnet.net"    = { v6 = local.web_v6, v4 = true, ttl = 300 }
      "lg.fplnet.net" = { v6 = local.web_v6, v4 = true, ttl = 300 }
      "v4.fplnet.net" = { v6 = null, v4 = true, ttl = 300 }
      "v6.fplnet.net" = { v6 = local.web_v6, v4 = false, ttl = 300 }
    },
    { for name, s in local.inventory.siteServices : name => { v6 = s.address, v4 = true, ttl = 3600 } if endswith(name, ".fplnet.net") },
  )
}

resource "cloudflare_dns_record" "web_aaaa" {
  for_each = { for name, n in local.web_names : name => n if n.v6 != null }

  zone_id = data.cloudflare_zone.forward.id
  name    = each.key
  type    = "AAAA"
  ttl     = each.value.ttl
  content = each.value.v6
  proxied = false
}

resource "cloudflare_dns_record" "web_a" {
  for_each = {
    for pair in setproduct([for name, n in local.web_names : name if n.v4], keys(local.web_v4)) : "${pair[0]} ${pair[1]}" => {
      name = pair[0]
      ip   = local.web_v4[pair[1]]
      ttl  = local.web_names[pair[0]].ttl
    }
  }

  zone_id = data.cloudflare_zone.forward.id
  name    = each.value.name
  type    = "A"
  ttl     = each.value.ttl
  content = each.value.ip
  proxied = false
}

resource "cloudflare_dns_record" "edge_a" {
  for_each = local.edge_uplinks

  zone_id = data.cloudflare_zone.forward.id
  name    = "${each.key}.fplnet.net"
  type    = "A"
  ttl     = 3600
  content = local.hosts_v4[each.value]
  proxied = false
}

# Advertises HTTP/3 and the ECH public key.
resource "cloudflare_dns_record" "https" {
  for_each = toset(["fplnet.net", "lg.fplnet.net"])

  zone_id = data.cloudflare_zone.forward.id
  name    = each.key
  type    = "HTTPS"
  ttl     = 300
  data = {
    priority = 1
    target   = "."
    value    = "alpn=\"h3,h2\" ech=\"${trimspace(file("${path.module}/fplnet-net.echconfig"))}\""
  }
}

# Only Let's Encrypt may issue, and only through DNS-01
resource "cloudflare_dns_record" "caa" {
  for_each = {
    issue     = "letsencrypt.org; validationmethods=dns-01"
    issuewild = ";"
    iodef     = "mailto:noc@lippok.eu"
  }

  zone_id = data.cloudflare_zone.forward.id
  name    = "fplnet.net"
  type    = "CAA"
  ttl     = 3600
  data = {
    flags = 0
    tag   = each.key
    value = each.value
  }
}
