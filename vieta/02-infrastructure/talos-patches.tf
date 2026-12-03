# Machine-config patches shared by the node types
locals {
  # Dual-stack.
  # The controller-manager gives each node a /24 and a /64.
  # ClusterIPs come from the site's ULA.
  k8s_pod_subnets     = ["10.244.0.0/16", local.vieta.podNetwork]
  k8s_service_subnets = ["10.96.0.0/12", "fd84:d57e:6e57:4100::/112"]

  k8s_cluster_dns = [cidrhost(local.k8s_service_subnets[0], 10)]

  vieta_v6_lan     = local.vieta.nodeNetwork
  vieta_v6_gateway = split("/", local.gw1_aah1.uplink.v6)[0]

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
        validSubnets = [local.athena_subnet, local.vieta_v6_lan]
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
              }
            ]
          }
        }
      }),
    ]
  }

  # Athena has no router advertisements, so each node's uplink gets a static IPv6 address,
  # f94:20::<last IPv4 octet> (gw1-aah1's BGP sessions in fplnet/nixos/hosts/gw1-aah1/bgp.nix use the same),
  # with gw1-aah1 as its default route.
  talos_nodes = {
    for name, kind in local.talos_node_kinds : name => {
      kind     = kind
      ip       = local.hosts[name].ipv4
      services = "${local.hosts[name].services}/${split("/", local.services_subnet)[1]}"
      uplink = {
        interface = local.talos_kinds[kind].nic
        addresses = ["${trimsuffix(local.vieta.nodeNetwork, "/64")}${split(".", local.hosts[name].ipv4)[3]}/64"]
        routes    = [{ network = "::/0", gateway = local.vieta_v6_gateway }]
      }
    }
  }

  talos_node_interfaces = merge(
    # A VM's services leg is its second NIC, which Proxmox tags.
    {
      for name, node in local.talos_nodes : name => [
        node.uplink,
        { deviceSelector = { hardwareAddr = local.hosts[name].servicesMac }, addresses = [node.services] },
      ] if node.kind == "vm"
    },
    # A Pi has a single NIC, so its services leg is a VLAN interface on it.
    {
      for name, node in local.talos_nodes : name => [
        merge(node.uplink, { vlans = [{ vlanId = local.services_vlan_id, addresses = [node.services] }] }),
      ] if node.kind == "pi"
    },
  )

  talos_node_patches = {
    for name, interfaces in local.talos_node_interfaces : name => yamlencode({
      machine = {
        network = {
          interfaces = interfaces
        }
      }
    })
  }
}
