# Machine-config patches, like Vieta's talos-patches.tf.
locals {
  k8s_pod_subnets     = ["10.245.0.0/16", "2a0c:b641:f95:8100::/56"]
  k8s_service_subnets = ["10.112.0.0/12", "fd84:d57e:6e57:5100::/112"]

  # Every node
  talos_base_patches = [
    # Accept Vault-issued client certificates.
    yamlencode({
      machine = {
        acceptedCAs = [{ crt = base64encode("${chomp(data.terraform_remote_state.vault.outputs.cluster_client_ca_pem["minerva-talos"])}\n") }]
      }
    }),
    yamlencode({
      apiVersion  = "v1alpha1"
      kind        = "KubeAPIServerCAConfig"
      acceptedCAs = ["${chomp(data.terraform_remote_state.vault.outputs.cluster_client_ca_pem["minerva-k8s"])}\n"]
    }),
    yamlencode({
      apiVersion   = "v1alpha1"
      kind         = "UnattendedInstallConfig"
      installer    = { image = "factory.talos.dev/installer/${talos_image_factory_schematic.vm.id}:${local.talos_version}" }
      provisioning = { diskSelector = { match = "disk.dev_path == \"/dev/sda\"" } }
    }),
    # Cilium replaces Flannel and kube-proxy.
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeFlannelCNIConfig"
      "$patch"   = "delete"
    }),
    # Talos' own logs to the alloy-agent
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
      nodeIP     = { validSubnets = [local.athena.network, local.services.ipv6Network] }
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeletConfig"
      clusterDNS = [cidrhost(local.k8s_service_subnets[0], 10)]
    }),
  ]

  talos_controlplane_patches = [
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeProxyConfig"
      enabled    = false
    }),
    # Metrics for Prometheus, as at Vieta.
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeControllerManagerConfig"
      extraArgs  = { "bind-address" = "0.0.0.0", "secure-port" = "10257" }
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeSchedulerConfig"
      extraArgs  = { "bind-address" = "0.0.0.0", "secure-port" = "10259" }
    }),
    yamlencode({
      cluster = {
        etcd = {
          advertisedSubnets = [local.athena.network]
          extraArgs         = { "listen-metrics-urls" = "http://0.0.0.0:2381" }
        }
      }
    }),
  ]

  talos_worker_patches = [
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "UserVolumeConfig"
      name       = "local-path-provisioner"
      provisioning = {
        diskSelector = { match = "disk.dev_path == \"/dev/sdb\"" }
        minSize      = "1GiB"
        grow         = true
      }
    }),
  ]

  # Gatus, on any node, checks Vieta's Prometheus over the site link (fplnet/nixos/modules/site-link.nix):
  vieta = jsondecode(file("${path.module}/../../inventory/vieta.json")).inventory.vieta
  site_link_routes = [
    for ip in distinct([for svc in ["prometheus", "loki"] : local.vieta.hosts[local.vieta[svc].host].ipv4 if try(local.vieta[svc].nodePort, null) != null]) :
    { destination = "${ip}/32", gateway = local.minerva.hosts["gw1-fbg1"].ipv4 }
  ]

  # Per node: its name and its two legs.
  talos_node_patches = {
    for name, node in local.talos_nodes : name => [
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "HostnameConfig"
        hostname   = node.k8sNode
        auto       = "off"
      }),
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "LinkAliasConfig"
        name       = "athena"
        selector   = { match = "mac(link.permanent_addr) == \"${node.mac}\"" }
      }),
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "LinkConfig"
        name       = "athena"
        addresses  = [{ address = node.athena_cidr }]
        routes     = concat([{ gateway = local.athena.gateway }], local.site_link_routes)
      }),
      yamlencode({
        apiVersion  = "v1alpha1"
        kind        = "ResolverConfig"
        nameservers = [{ address = local.athena.gateway }]
      }),
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "LinkAliasConfig"
        name       = "services"
        selector   = { match = "mac(link.permanent_addr) == \"${node.servicesMac}\"" }
      }),
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "LinkConfig"
        name       = "services"
        addresses  = [{ address = node.services_cidr }, { address = node.services6_cidr }]
        routes = [
          { destination = local.services.network, table = "30" },
          { gateway = local.services.gateway, table = "30" },
          { gateway = split("/", local.services_gateway.v6)[0] },
        ]
      }),
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "RoutingRuleConfig"
        name       = "1100"
        src        = local.services.network
        table      = "30"
      }),
      # Traffic to pods stays in the main table.
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "RoutingRuleConfig"
        name       = "1099"
        dst        = local.k8s_pod_subnets[0]
        table      = "main"
      }),
    ]
  }
}
