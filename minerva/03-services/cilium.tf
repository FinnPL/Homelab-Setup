# Vieta's Cilium without its metrics, Hubble and Gateway API, which come with the services that need them.
resource "helm_release" "cilium" {
  name       = "cilium"
  repository = "https://helm.cilium.io/"
  chart      = "cilium"
  version    = "1.20.5"
  namespace  = "kube-system"
  timeout    = 600

  values = [
    yamlencode({
      kubeProxyReplacement = "true"
      k8sServiceHost       = "127.0.0.1"
      k8sServicePort       = 7445

      ipam                 = { mode = "kubernetes" }
      ipv6                 = { enabled = true }
      enableIPv6Masquerade = false
      k8s = {
        requireIPv4PodCIDR = true
        requireIPv6PodCIDR = true
      }

      l2announcements = { enabled = true }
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
      interfaces      = ["^ens19$"]
      loadBalancerIPs = true
    }
  })

  depends_on = [helm_release.cilium]
}
