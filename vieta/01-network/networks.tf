locals {
  vieta    = jsondecode(file("${path.module}/../../inventory/vieta.json")).inventory.vieta
  athena   = local.vieta.vlans.athena
  services = local.vieta.vlans.services

  # DHCP hands out .20 up to the address before the Cilium LB range.
  lb_first_host = tonumber(split(".", cidrhost(local.athena.loadBalancers, 0))[3])
  blocky        = local.services.loadBalancerIPs.dns
  ntp1          = local.vieta.hosts.ntp1.ipv4
}

resource "unifi_network" "athena" {
  name    = "tf-Athena"
  purpose = "corporate"
  vlan    = local.athena.vlan
  subnet  = "${local.athena.gateway}/${split("/", local.athena.network)[1]}"

  dhcp_server = {
    enabled = true
    start   = cidrhost(local.athena.network, 20)
    stop    = cidrhost(local.athena.network, local.lb_first_host - 1)
    ntp = {
      enabled = true
      servers = [local.ntp1]
    }
  }

  network_isolation = true
}

resource "unifi_network" "services" {
  name               = "tf-Services"
  purpose            = "corporate"
  vlan               = local.services.vlan
  subnet             = "${local.services.gateway}/${split("/", local.services.network)[1]}"
  setting_preference = "manual"

  dhcp_server = {
    enabled = false
    start   = cidrhost(local.services.network, 20)
    stop    = cidrhost(local.services.network, 199)
  }

  network_isolation = true
}

resource "unifi_network" "default" {
  name    = "tf-Default"
  purpose = "corporate"
  vlan    = 10
  subnet  = "10.10.10.1/24"

  dhcp_server = {
    enabled = true
    start   = "10.10.10.20"
    stop    = "10.10.10.254"
    dns = {
      enabled = true
      servers = [local.blocky]
    }
    ntp = {
      enabled = true
      servers = [local.ntp1]
    }
  }

  network_isolation = true
  multicast_dns     = true
}

data "unifi_network" "management" {
  name = "Default"
}
