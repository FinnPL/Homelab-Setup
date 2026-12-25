# Devices that use Tailscale DNS resolve through the sites' own resolvers (Blocky, Unbound)
#
# Machines must not take this DNS: CI runners must pass --accept-dns=false as the tag:ci has no grant to the resolvers.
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
