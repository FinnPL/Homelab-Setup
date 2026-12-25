# Vieta's Cilium without Hubble, which comes with the services that need it.
resource "helm_release" "cilium" {
  name       = "cilium"
  repository = "https://helm.cilium.io/"
  chart      = "cilium"
  version    = "1.20.6"
  namespace  = "kube-system"
  timeout    = 600

  values = [
    yamlencode({
      kubeProxyReplacement = "true"
      k8sServiceHost       = "127.0.0.1"
      k8sServicePort       = 7445

      socketLB = { hostNamespaceOnly = true }

      rollOutCiliumPods = true

      # Agent and operator metrics for Prometheus
      prometheus = {
        enabled        = true
        serviceMonitor = { enabled = true, interval = "30s", labels = { release = "kube-prometheus-stack" } }
      }
      operator = {
        rollOutPods = true
        prometheus = {
          enabled        = true
          serviceMonitor = { enabled = true, interval = "30s", labels = { release = "kube-prometheus-stack" } }
        }
      }

      ipam                 = { mode = "kubernetes" }
      ipv6                 = { enabled = true }
      enableIPv6Masquerade = false
      k8s = {
        requireIPv4PodCIDR = true
        requireIPv6PodCIDR = true
      }

      bgpControlPlane = { enabled = true }
      l2announcements = { enabled = true }
      gatewayAPI      = { enabled = true }
      hubble          = { enabled = false }

      # Talos mounts the cgroups itself and does not allow SYS_MODULE.
      cgroup = {
        autoMount = { enabled = false }
        hostRoot  = "/sys/fs/cgroup"
      }
      securityContext = {
        capabilities = {
          ciliumAgent = [
            "CHOWN", "KILL", "NET_ADMIN", "NET_RAW", "IPC_LOCK",
            "SYS_ADMIN", "SYS_RESOURCE", "DAC_OVERRIDE", "FOWNER", "SETGID", "SETUID"
          ]
          cleanCiliumState = ["NET_ADMIN", "SYS_ADMIN", "SYS_RESOURCE"]
        }
      }
    })
  ]

  depends_on = [helm_release.prometheus_operator_crds, kubectl_manifest.gateway_api_crds]
}

resource "kubectl_manifest" "load_balancer_pool" {
  yaml_body = yamlencode({
    apiVersion = "cilium.io/v2"
    kind       = "CiliumLoadBalancerIPPool"
    metadata   = { name = "services" }
    spec       = { blocks = [{ cidr = local.minerva.vlans.services.loadBalancers }] }
  })

  depends_on = [helm_release.cilium]
}

# The nodes answer ARP for the LoadBalancer IPs on their services leg.
resource "kubectl_manifest" "l2_policy" {
  yaml_body = yamlencode({
    apiVersion = "cilium.io/v2alpha1"
    kind       = "CiliumL2AnnouncementPolicy"
    metadata   = { name = "services" }
    spec = {
      serviceSelector = { matchExpressions = [{ key = "lippok.dev/public", operator = "DoesNotExist" }] }
      interfaces      = ["^ens19$"]
      loadBalancerIPs = true
    }
  })

  depends_on = [helm_release.cilium]
}

resource "kubectl_manifest" "bgp_pods" {
  yaml_body = yamlencode({
    apiVersion = "cilium.io/v2"
    kind       = "CiliumBGPAdvertisement"
    metadata   = { name = "pods", labels = { advertise = "gw1-fbg1" } }
    spec       = { advertisements = [{ advertisementType = "PodCIDR" }] }
  })

  depends_on = [helm_release.cilium]
}

resource "kubectl_manifest" "bgp_peer" {
  yaml_body = yamlencode({
    apiVersion = "cilium.io/v2"
    kind       = "CiliumBGPPeerConfig"
    metadata   = { name = "gw1-fbg1" }
    spec = {
      timers          = { holdTimeSeconds = 9, keepAliveTimeSeconds = 3, connectRetryTimeSeconds = 5 }
      gracefulRestart = { enabled = true, restartTimeSeconds = 120 }
      families = [{
        afi            = "ipv6"
        safi           = "unicast"
        advertisements = { matchLabels = { advertise = "gw1-fbg1" } }
      }]
    }
  })

  depends_on = [kubectl_manifest.bgp_pods, kubectl_manifest.bgp_public_services]
}

resource "kubectl_manifest" "bgp_cluster" {
  yaml_body = yamlencode({
    apiVersion = "cilium.io/v2"
    kind       = "CiliumBGPClusterConfig"
    metadata   = { name = "gw1-fbg1" }
    spec = {
      nodeSelector = { matchLabels = { "kubernetes.io/os" = "linux" } }
      bgpInstances = [{
        name     = "minerva"
        localASN = local.minerva.cluster.asn
        peers = [{
          name          = "gw1-fbg1"
          peerASN       = local.fplnet.asn
          peerAddress   = split("/", local.fplnet.routers["gw1-fbg1"].interfaces.services.v6)[0]
          peerConfigRef = { name = "gw1-fbg1" }
        }]
      }]
    }
  })

  depends_on = [kubectl_manifest.bgp_peer]
}

# The f92 site anycast
resource "kubectl_manifest" "site_anycast_pool" {
  yaml_body = yamlencode({
    apiVersion = "cilium.io/v2"
    kind       = "CiliumLoadBalancerIPPool"
    metadata   = { name = "public-site-anycast" }
    spec = {
      blocks          = [{ cidr = cidrsubnet(local.fplnet.prefixes.siteAnycast, 16, 0) }]
      serviceSelector = { matchLabels = { "lippok.dev/public" = "site-anycast" } }
    }
  })

  depends_on = [helm_release.cilium]
}

resource "kubectl_manifest" "public_minerva_pool" {
  yaml_body = yamlencode({
    apiVersion = "cilium.io/v2"
    kind       = "CiliumLoadBalancerIPPool"
    metadata   = { name = "public-minerva" }
    spec = {
      blocks          = [{ cidr = local.minerva.cluster.publicServicePool }]
      serviceSelector = { matchLabels = { "lippok.dev/public" = "minerva" } }
    }
  })

  depends_on = [helm_release.cilium]
}

resource "kubectl_manifest" "bgp_public_services" {
  yaml_body = yamlencode({
    apiVersion = "cilium.io/v2"
    kind       = "CiliumBGPAdvertisement"
    metadata   = { name = "public-services", labels = { advertise = "gw1-fbg1" } }
    spec = {
      advertisements = [{
        advertisementType = "Service"
        service           = { addresses = ["LoadBalancerIP"] }
        selector          = { matchExpressions = [{ key = "lippok.dev/public", operator = "Exists" }] }
      }]
    }
  })

  depends_on = [helm_release.cilium]
}

data "http" "gateway_api_crds" {
  url = "https://github.com/kubernetes-sigs/gateway-api/releases/download/${var.gateway_api_version}/standard-install.yaml"
}

data "kubectl_file_documents" "gateway_api_crds" {
  content = data.http.gateway_api_crds.response_body
}

resource "kubectl_manifest" "gateway_api_crds" {
  for_each          = data.kubectl_file_documents.gateway_api_crds.manifests
  yaml_body         = each.value
  server_side_apply = true
  wait              = true
}
