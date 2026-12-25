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
      # Services are translated per packet for pods, not at their sockets: the Tailscale
      # Connector forwards tailnet packets to LoadBalancer VIPs, and a forwarded packet never
      # passes a socket. gatewayAPI forces this too; set here so it does not hang on that.
      socketLB          = { hostNamespaceOnly = true }
      rollOutCiliumPods = true
      updateStrategy = {
        rollingUpdate = { maxUnavailable = 1 }
      }
      ipam = {
        mode = "kubernetes"
      }
      ipv6 = {
        enabled = true
      }
      enableIPv6Masquerade = false
      k8s = {
        requireIPv4PodCIDR = true
        requireIPv6PodCIDR = true
      }
      bgpControlPlane = {
        enabled = true
      }

      l2announcements = {
        enabled = true
      }
      gatewayAPI = {
        enabled = true
      }
      cgroup = {
        autoMount = {
          enabled = false
        }
        hostRoot = "/sys/fs/cgroup"
      }
      securityContext = {
        capabilities = {
          ciliumAgent = [
            "CHOWN", "KILL", "NET_ADMIN", "NET_RAW", "IPC_LOCK",
            "SYS_ADMIN", "SYS_RESOURCE", "DAC_OVERRIDE", "FOWNER", "SETGID", "SETUID"
          ]
          cleanCiliumState = [
            "NET_ADMIN", "SYS_ADMIN", "SYS_RESOURCE"
          ]
        }
      }

      tls = {
        ca = {
          cert = base64encode(tls_self_signed_cert.internal_ca.cert_pem)
          key  = base64encode(tls_private_key.internal_ca.private_key_pem)
        }
        caBundle = {
          enabled   = true
          name      = "cilium-root-ca.crt"
          key       = "ca.crt"
          useSecret = false
          content   = tls_self_signed_cert.internal_ca.cert_pem
        }
      }

      hubble = {
        enabled = true
        tls = {
          auto = {
            enabled              = true
            method               = "certmanager"
            certValidityDuration = 90
            certManagerIssuerRef = {
              group = "cert-manager.io"
              kind  = "ClusterIssuer"
              name  = "internal-ca-issuer"
            }
          }
        }
        relay = {
          enabled = true
          prometheus = {
            enabled = true
            serviceMonitor = {
              enabled  = true
              interval = "30s"
              labels = {
                release = "kube-prometheus-stack"
              }
            }
          }
        }
        ui = {
          enabled = true
        }
        metrics = {
          enableOpenMetrics = true
          enabled = [
            "dns:query;ignoreAAAA",
            "drop:sourceContext=namespace|reserved-identity;destinationContext=namespace|reserved-identity",
            "tcp",
            "icmp"
          ]
          serviceMonitor = {
            enabled  = true
            interval = "30s"
            labels = {
              release = "kube-prometheus-stack"
            }
          }
        }
      }

      prometheus = {
        enabled = true
        serviceMonitor = {
          enabled  = true
          interval = "30s"
          labels = {
            release = "kube-prometheus-stack"
          }
        }
      }

      # Envoy serves the Gateway. Of ~5700 series per node only requests, status classes, latency
      # and backend health are kept; backend_namespace/backend come from the route's cluster name.
      envoy = {
        prometheus = {
          serviceMonitor = {
            enabled  = true
            interval = "30s"
            labels = {
              release = "kube-prometheus-stack"
            }
            metricRelabelings = [
              {
                sourceLabels = ["__name__"]
                regex        = "envoy_(cluster_upstream_rq_(xx|total|timeout|time_bucket|time_sum|time_count)|cluster_upstream_cx_(active|connect_fail)|cluster_membership_(healthy|total)|http_downstream_rq_(xx|total)|http_downstream_cx_active|server_(live|uptime|memory_allocated))"
                action       = "keep"
              },
              {
                sourceLabels = ["envoy_cluster_name"]
                regex        = "gateway/[^/]+/([^_]+)_(.+)_[0-9]+"
                targetLabel  = "backend_namespace"
                replacement  = "$1"
              },
              {
                sourceLabels = ["envoy_cluster_name"]
                regex        = "gateway/[^/]+/([^_]+)_(.+)_[0-9]+"
                targetLabel  = "backend"
                replacement  = "$2"
              },
            ]
          }
        }
      }

      operator = {
        rollOutPods = true
        prometheus = {
          enabled = true
          serviceMonitor = {
            enabled  = true
            interval = "30s"
            labels = {
              release = "kube-prometheus-stack"
            }
          }
        }
      }
    })
  ]
  depends_on = [kubectl_manifest.gateway_api_crds]
}

resource "kubectl_manifest" "cilium_ip_pool" {
  yaml_body = yamlencode({
    apiVersion = "cilium.io/v2alpha1"
    kind       = "CiliumLoadBalancerIPPool"
    metadata = {
      name = "homelab-pool"
    }
    spec = {
      blocks = [for vlan in local.vieta.vlans : { cidr = vlan.loadBalancers } if can(vlan.loadBalancers)]
    }
  })

  depends_on = [helm_release.cilium]
}

# Public IPv6 for Services labelled lippok.dev/public, announced to gw1-aah1 over BGP and reached
locals {
  vieta = jsondecode(file("${path.module}/../../inventory/vieta.json")).inventory.vieta

  public_v6_pools = {
    vieta        = local.vieta.cluster.publicServicePool
    site-anycast = cidrsubnet(local.fplnet.prefixes.siteAnycast, 16, 0) # its first /64
  }
}

resource "kubectl_manifest" "cilium_public_v6_pool" {
  for_each = local.public_v6_pools

  yaml_body = yamlencode({
    apiVersion = "cilium.io/v2"
    kind       = "CiliumLoadBalancerIPPool"
    metadata = {
      name = "public-${each.key}"
    }
    spec = {
      blocks = [{ cidr = each.value }]
      serviceSelector = {
        matchLabels = { "lippok.dev/public" = each.key }
      }
    }
  })

  depends_on = [helm_release.cilium]
}

resource "kubectl_manifest" "cilium_l2_policy" {
  yaml_body = yamlencode({
    apiVersion = "cilium.io/v2alpha1"
    kind       = "CiliumL2AnnouncementPolicy"
    metadata = {
      name = "homelab-l2-policy"
    }
    spec = {
      nodeSelector = {
        matchExpressions = [] # Selects all nodes
      }
      serviceSelector = {
        matchExpressions = [{ key = "lippok.dev/public", operator = "DoesNotExist" }]
      }
      interfaces      = ["^end0\\.30$", "^ens19$"]
      externalIPs     = true
      loadBalancerIPs = true
    }
  })

  depends_on = [helm_release.cilium]
}

resource "kubectl_manifest" "cilium_bgp_cluster" {
  yaml_body = yamlencode({
    apiVersion = "cilium.io/v2"
    kind       = "CiliumBGPClusterConfig"
    metadata = {
      name = "gw1-aah1"
    }
    spec = {
      nodeSelector = {
        matchLabels = {
          "kubernetes.io/os" = "linux"
        }
      }
      bgpInstances = [
        {
          name     = "vieta"
          localASN = local.vieta.cluster.asn
          # gw1-aah1 in the services VLAN.
          peers = [
            {
              name          = "gw1-aah1-services"
              peerASN       = local.fplnet.asn
              peerAddress   = split("/", local.fplnet.routers["gw1-aah1"].interfaces.services.v6)[0]
              peerConfigRef = { name = "gw1-aah1" }
            },
          ]
        }
      ]
    }
  })

  depends_on = [kubectl_manifest.cilium_bgp_peer]
}

resource "kubectl_manifest" "cilium_bgp_peer" {
  yaml_body = yamlencode({
    apiVersion = "cilium.io/v2"
    kind       = "CiliumBGPPeerConfig"
    metadata = {
      name = "gw1-aah1"
    }
    spec = {
      timers = {
        holdTimeSeconds         = 9
        keepAliveTimeSeconds    = 3
        connectRetryTimeSeconds = 5
      }
      gracefulRestart = {
        enabled            = true
        restartTimeSeconds = 120
      }
      families = [
        {
          afi  = "ipv6"
          safi = "unicast"
          advertisements = {
            matchLabels = {
              advertise = "gw1-aah1"
            }
          }
        }
      ]
    }
  })

  depends_on = [kubectl_manifest.cilium_bgp_advertisement, kubectl_manifest.cilium_bgp_public_services]
}

resource "kubectl_manifest" "cilium_bgp_advertisement" {
  yaml_body = yamlencode({
    apiVersion = "cilium.io/v2"
    kind       = "CiliumBGPAdvertisement"
    metadata = {
      name = "pod-cidr"
      labels = {
        advertise = "gw1-aah1"
      }
    }
    spec = {
      advertisements = [
        {
          advertisementType = "PodCIDR"
        }
      ]
    }
  })

  depends_on = [helm_release.cilium]
}

# externalTrafficPolicy Local: only nodes running a ready pod announce the address.
resource "kubectl_manifest" "cilium_bgp_public_services" {
  yaml_body = yamlencode({
    apiVersion = "cilium.io/v2"
    kind       = "CiliumBGPAdvertisement"
    metadata = {
      name = "public-services"
      labels = {
        advertise = "gw1-aah1"
      }
    }
    spec = {
      advertisements = [
        {
          advertisementType = "Service"
          service           = { addresses = ["LoadBalancerIP"] }
          selector = {
            matchExpressions = [{ key = "lippok.dev/public", operator = "Exists" }]
          }
        }
      ]
    }
  })

  depends_on = [helm_release.cilium]
}

resource "kubectl_manifest" "hubble_ui_http_route" {
  yaml_body = yamlencode({
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "HTTPRoute"
    metadata = {
      name      = "hubble-ui"
      namespace = "kube-system"
    }
    spec = {
      parentRefs = [
        {
          name        = "main-gateway"
          namespace   = kubernetes_namespace_v1.gateway.metadata[0].name
          sectionName = "https"
        }
      ]
      hostnames = [
        "hubble.lippok.dev"
      ]
      rules = [
        {
          backendRefs = [
            {
              name = "hubble-ui"
              port = 80
            }
          ]
        }
      ]
    }
  })

  depends_on = [
    helm_release.cilium,
    kubectl_manifest.main_gateway
  ]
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
