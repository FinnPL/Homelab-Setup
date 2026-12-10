# Zone-based firewall:
# tf-Athena (VLAN 20) is management only.
# tf-Services (VLAN 30) reaches nothing internal.
#
# - Athena -> the services VLAN's Gateway LB (443) and ntp1 (123)
# - Internal (tf-Default and the management LAN) -> the services VLAN's Gateway LB (443), Blocky (53) and ntp1 (123)

data "unifi_firewall_zone" "internal" {
  name = "Internal"
}

data "unifi_firewall_zone" "external" {
  name = "External"
}

resource "unifi_firewall_zone" "athena_lan" {
  name        = "tf-Athena"
  network_ids = [unifi_network.athena.id]
}

resource "unifi_firewall_zone" "services" {
  name        = "tf-Services"
  network_ids = [unifi_network.services.id]
}

resource "unifi_firewall_policy" "internal_to_services_gateway" {
  name                 = "tf-allow-internal-to-services-gateway"
  action               = "ALLOW"
  protocol             = "tcp"
  create_allow_respond = true

  source = {
    zone_id         = data.unifi_firewall_zone.internal.id
    matching_target = "ANY"
  }

  destination = {
    zone_id            = unifi_firewall_zone.services.id
    matching_target    = "IP"
    ips                = [local.services.loadBalancerIPs.gateway]
    port_matching_type = "SPECIFIC"
    port               = "443"
  }
}

resource "unifi_firewall_policy" "athena_to_services_gateway" {
  name                 = "tf-allow-athena-to-services-gateway"
  action               = "ALLOW"
  protocol             = "tcp"
  create_allow_respond = true

  source = {
    zone_id         = unifi_firewall_zone.athena_lan.id
    matching_target = "ANY"
  }

  destination = {
    zone_id            = unifi_firewall_zone.services.id
    matching_target    = "IP"
    ips                = [local.services.loadBalancerIPs.gateway]
    port_matching_type = "SPECIFIC"
    port               = "443"
  }
}

resource "unifi_firewall_policy" "internal_to_services_blocky" {
  name                 = "tf-allow-internal-to-services-blocky"
  action               = "ALLOW"
  protocol             = "tcp_udp"
  create_allow_respond = true

  source = {
    zone_id         = data.unifi_firewall_zone.internal.id
    matching_target = "ANY"
  }

  destination = {
    zone_id            = unifi_firewall_zone.services.id
    matching_target    = "IP"
    ips                = [local.blocky]
    port_matching_type = "SPECIFIC"
    port               = "53"
  }
}

resource "unifi_firewall_policy" "internal_to_ntp1" {
  name                 = "tf-allow-internal-to-ntp1"
  action               = "ALLOW"
  protocol             = "udp"
  create_allow_respond = true

  source = {
    zone_id         = data.unifi_firewall_zone.internal.id
    matching_target = "ANY"
  }

  destination = {
    zone_id            = unifi_firewall_zone.services.id
    matching_target    = "IP"
    ips                = [local.ntp1]
    port_matching_type = "SPECIFIC"
    port               = "123"
  }
}

resource "unifi_firewall_policy" "athena_to_ntp1" {
  name                 = "tf-allow-athena-to-ntp1"
  action               = "ALLOW"
  protocol             = "udp"
  create_allow_respond = true

  source = {
    zone_id         = unifi_firewall_zone.athena_lan.id
    matching_target = "ANY"
  }

  destination = {
    zone_id            = unifi_firewall_zone.services.id
    matching_target    = "IP"
    ips                = [local.ntp1]
    port_matching_type = "SPECIFIC"
    port               = "123"
  }
}

resource "unifi_firewall_policy" "athena_to_athenalink" {
  name     = "tf-allow-athena-to-external"
  action   = "ALLOW"
  protocol = "all"

  source = {
    zone_id         = unifi_firewall_zone.athena_lan.id
    matching_target = "ANY"
  }

  destination = {
    zone_id         = data.unifi_firewall_zone.external.id
    matching_target = "IP"
    ips             = ["10.0.3.2"]
  }
}

resource "unifi_firewall_policy" "block_internal_to_athenalink" {
  name     = "tf-block-internal-to-athenalink"
  action   = "BLOCK"
  protocol = "all"

  source = {
    zone_id         = data.unifi_firewall_zone.internal.id
    matching_target = "ANY"
  }

  destination = {
    zone_id         = data.unifi_firewall_zone.external.id
    matching_target = "IP"
    ips             = ["10.0.3.2"]
  }
}
