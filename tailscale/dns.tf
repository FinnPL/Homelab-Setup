# Devices that use Tailscale DNS resolve through the sites' own resolvers (Blocky,
# Unbound), reached over the tailnet through each site's Connector. Both sites answer, so
# either can be down. use_with_exit_node keeps them when an exit node is on; without it
# clients switch to the exit node's resolver and lose the filtering.
#
# Machines must not take this DNS: CI runners pass --accept-dns=false (tag:ci has no grant
# to the resolvers), and the Connectors run without it.
locals {
  dns_resolvers = [
    for site in ["vieta", "minerva"] :
    jsondecode(file("${path.module}/../inventory/${site}.json")).inventory[site].vlans.services.loadBalancerIPs.dns
  ]
}

resource "tailscale_dns_configuration" "tailnet" {
  magic_dns          = true
  override_local_dns = true

  dynamic "nameservers" {
    for_each = local.dns_resolvers
    content {
      address            = nameservers.value
      use_with_exit_node = true
    }
  }
}
