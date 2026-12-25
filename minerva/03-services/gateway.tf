resource "kubernetes_namespace_v1" "gateway" {
  metadata {
    name = "gateway"
  }
}

resource "kubectl_manifest" "wildcard_certificate" {
  yaml_body = yamlencode({
    apiVersion = "cert-manager.io/v1"
    kind       = "Certificate"
    metadata = {
      name      = "wildcard-minerva-lippok-dev"
      namespace = kubernetes_namespace_v1.gateway.metadata[0].name
    }
    spec = {
      secretName = "wildcard-minerva-lippok-dev-tls"
      issuerRef = {
        name = "letsencrypt-prod"
        kind = "ClusterIssuer"
      }
      dnsNames = ["*.minerva.lippok.dev"]
    }
  })

  depends_on = [kubectl_manifest.letsencrypt_prod]
}

# *.minerva.lippok.dev (vieta/03-services/dns.tf) points here.
resource "kubectl_manifest" "main_gateway" {
  yaml_body = yamlencode({
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "Gateway"
    metadata = {
      name      = "main-gateway"
      namespace = kubernetes_namespace_v1.gateway.metadata[0].name
    }
    spec = {
      gatewayClassName = "cilium"
      addresses        = [{ type = "IPAddress", value = local.minerva.vlans.services.loadBalancerIPs.gateway }]
      listeners = [
        {
          name          = "http"
          protocol      = "HTTP"
          port          = 80
          allowedRoutes = { namespaces = { from = "All" } }
        },
        {
          name     = "https"
          protocol = "HTTPS"
          port     = 443
          tls = {
            mode            = "Terminate"
            certificateRefs = [{ name = "wildcard-minerva-lippok-dev-tls" }]
          }
          allowedRoutes = { namespaces = { from = "All" } }
        }
      ]
    }
  })

  depends_on = [
    helm_release.cilium,
    kubectl_manifest.gateway_api_crds,
    kubectl_manifest.wildcard_certificate
  ]
}

resource "kubectl_manifest" "http_to_https_redirect" {
  yaml_body = yamlencode({
    apiVersion = "gateway.networking.k8s.io/v1"
    kind       = "HTTPRoute"
    metadata = {
      name      = "http-to-https-redirect"
      namespace = kubernetes_namespace_v1.gateway.metadata[0].name
    }
    spec = {
      parentRefs = [
        {
          name        = "main-gateway"
          namespace   = kubernetes_namespace_v1.gateway.metadata[0].name
          sectionName = "http"
        }
      ]
      rules = [
        {
          filters = [
            {
              type            = "RequestRedirect"
              requestRedirect = { scheme = "https", port = 443, statusCode = 301 }
            }
          ]
        }
      ]
    }
  })

  depends_on = [kubectl_manifest.main_gateway]
}
