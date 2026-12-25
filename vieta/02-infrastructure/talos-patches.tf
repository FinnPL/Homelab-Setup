# Machine-config patches shared by the node types
locals {
  # Dual-stack.
  # The controller-manager gives each node a /24 and a /64.
  # ClusterIPs come from the site's ULA.
  k8s_pod_subnets     = ["10.244.0.0/16", local.vieta.cluster.podNetwork]
  k8s_service_subnets = ["10.96.0.0/12", "fd84:d57e:6e57:4100::/112"]

  k8s_cluster_dns = [cidrhost(local.k8s_service_subnets[0], 10)]

  # A node's IPv6 lives in the services VLAN, routed by gw1-aah1.
  vieta_v6_nodes   = local.vieta.vlans.services.ipv6Network
  vieta_v6_gateway = split("/", local.gw1_aah1.interfaces.services.v6)[0]

  talos_base_patches = [
    # Accept Vault-issued client certificates.
    yamlencode({
      machine = {
        acceptedCAs = [{ crt = base64encode("${chomp(data.terraform_remote_state.vault.outputs.cluster_client_ca_pem.talos)}\n") }]
      }
    }),
    yamlencode({
      apiVersion  = "v1alpha1"
      kind        = "KubeAPIServerCAConfig"
      acceptedCAs = ["${chomp(data.terraform_remote_state.vault.outputs.cluster_client_ca_pem.k8s)}\n"]
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeFlannelCNIConfig"
      "$patch"   = "delete"
    }),
    yamlencode({
      machine = {
        logging = {
          destinations = [
            {
              endpoint = "udp://127.0.0.1:5140"
              format   = "json_lines"
            }
          ]
        }
      }
    }),
    yamlencode({
      apiVersion     = "v1alpha1"
      kind           = "KubeNetworkConfig"
      podSubnets     = local.k8s_pod_subnets
      serviceSubnets = local.k8s_service_subnets
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeNodeConfig"
      nodeIP = {
        validSubnets = [local.athena_subnet, local.vieta_v6_nodes]
      }
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeletConfig"
      clusterDNS = local.k8s_cluster_dns
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "TimeSyncConfig"
      ntp = {
        servers = [local.vieta.hosts.ntp1.ipv4, "time.cloudflare.com"]
      }
    }),
  ]

  # Per hardware kind: the uplink NIC and the Image Factory schematic
  # (qemu-guest-agent on the Proxmox VMs, the Raspberry Pi overlay on the Pis).
  talos_kinds = {
    vm = { nic = "ens18", schematic = talos_image_factory_schematic.this.id }
    pi = { nic = "end0", schematic = talos_image_factory_schematic.pi.id }
  }

  talos_kind_patches = {
    for kind, k in local.talos_kinds : kind => [
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "UnattendedInstallConfig"
        installer = {
          image = "factory.talos.dev/installer/${k.schematic}:${local.talos_version}"
        }
        provisioning = {
          diskSelector = {
            match = "disk.dev_path == \"/dev/sda\""
          }
        }
      }),
      yamlencode({
        machine = {
          network = {
            interfaces = [
              {
                interface = k.nic
                dhcp      = true
                routes    = local.site_link_routes
              }
            ]
          }
        }
      }),
    ]
  }

  # Athena is IPv4 only (DHCP on the uplink, talos_kind_patches). IPv6 lives in the services VLAN, which has
  # no router advertisements: each node gets <services /64>::<last IPv4 octet> (gw1-aah1's BGP sessions in
  # fplnet/nixos/hosts/gw1-aah1/bgp.nix use the same), with gw1-aah1 as its default route.
  talos_nodes = {
    for name, kind in local.talos_node_kinds : name => {
      kind      = kind
      ip        = local.hosts[name].ipv4
      nic       = local.talos_kinds[kind].nic
      services  = "${local.hosts[name].services}/${split("/", local.services_subnet)[1]}"
      services6 = "${trimsuffix(local.vieta.vlans.services.ipv6Network, "/64")}${split(".", local.hosts[name].ipv4)[3]}/64"
    }
  }

  # The IPv4 default route stays on Athena, but the LoadBalancer VIPs answer in the services VLAN.
  # IPv6 has its default route here, in the main table.
  services_table         = tostring(local.services_vlan_id)
  services_rule_priority = tostring(1000 + local.services_vlan_id)
  services_routes = [
    { destination = local.services_subnet, table = local.services_table },
    { gateway = local.vieta.vlans.services.gateway, table = local.services_table },
    { gateway = local.vieta_v6_gateway },
  ]

  talos_services_legs = merge(
    # A VM's services leg is its second NIC, which Proxmox tags; it is found by MAC.
    {
      for name, node in local.talos_nodes : name => [
        {
          apiVersion = "v1alpha1"
          kind       = "LinkAliasConfig"
          name       = "services"
          selector   = { match = "mac(link.permanent_addr) == \"${local.hosts[name].servicesMac}\"" }
        },
        {
          apiVersion = "v1alpha1"
          kind       = "LinkConfig"
          name       = "services"
          addresses  = [{ address = node.services }, { address = node.services6 }]
          routes     = local.services_routes
        },
      ] if node.kind == "vm"
    },
    # A Pi has a single NIC, so its services leg is a VLAN interface on it.
    {
      for name, node in local.talos_nodes : name => [
        {
          apiVersion = "v1alpha1"
          kind       = "VLANConfig"
          name       = "${node.nic}.${local.services_vlan_id}"
          vlanID     = local.services_vlan_id
          parent     = node.nic
          addresses  = [{ address = node.services }, { address = node.services6 }]
          routes     = local.services_routes
        },
      ] if node.kind == "pi"
    },
  )

  # Grafana and Gatus, on any node, read Minerva's Prometheus and Loki over the site link
  minerva = jsondecode(file("${path.module}/../../inventory/minerva.json")).inventory.minerva
  site_link_routes = [
    for ip in distinct([for svc in ["prometheus", "loki"] : local.minerva.hosts[local.minerva[svc].host].ipv4 if try(local.minerva[svc].nodePort, null) != null]) :
    { network = "${ip}/32", gateway = split("/", local.gw1_aah1.uplink.v4)[0] }
  ]

  talos_node_patches = {
    for name, node in local.talos_nodes : name => concat(
      [for doc in local.talos_services_legs[name] : yamlencode(doc)],
      [yamlencode({
        apiVersion = "v1alpha1"
        kind       = "RoutingRuleConfig"
        name       = local.services_rule_priority
        src        = local.services_subnet
        table      = local.services_table
      })],
      [yamlencode({
        apiVersion = "v1alpha1"
        kind       = "RoutingRuleConfig"
        name       = tostring(tonumber(local.services_rule_priority) - 1)
        dst        = local.k8s_pod_subnets[0]
        table      = "main"
      })],
    )
  }
}
