# Certificates from Let's Encrypt over DNS-01, for the DoH relay.
resource "kubernetes_namespace_v1" "cert_manager" {
  metadata {
    name = "cert-manager"
  }
}

resource "helm_release" "cert_manager" {
  name            = "cert-manager"
  repository      = "https://charts.jetstack.io"
  chart           = "cert-manager"
  version         = "v1.22.0"
  namespace       = kubernetes_namespace_v1.cert_manager.metadata[0].name
  timeout         = 600
  cleanup_on_fail = true

  values = [
    yamlencode({
      crds = {
        enabled = true
      }
      extraArgs = [
        "--dns01-recursive-nameservers-only",
        "--dns01-recursive-nameservers=https://1.1.1.1/dns-query,https://1.0.0.1/dns-query",
      ]
      prometheus = {
        servicemonitor = {
          enabled = true
          labels  = { release = "kube-prometheus-stack" }
        }
      }
      resources = {
        requests = { cpu = "10m", memory = "64Mi" }
        limits   = { memory = "128Mi" }
      }
      cainjector = {
        resources = {
          requests = { cpu = "10m", memory = "128Mi" }
          limits   = { memory = "256Mi" }
        }
      }
      webhook = {
        resources = {
          requests = { cpu = "10m", memory = "32Mi" }
          limits   = { memory = "64Mi" }
        }
      }
      startupapicheck = {
        resources = {
          requests = { cpu = "10m", memory = "32Mi" }
          limits   = { memory = "64Mi" }
        }
      }
    })
  ]

  depends_on = [helm_release.cilium, helm_release.prometheus_operator_crds]
}

resource "kubectl_manifest" "cloudflare_api_token" {
  yaml_body = yamlencode({
    apiVersion = "external-secrets.io/v1"
    kind       = "ExternalSecret"
    metadata   = { name = "cloudflare-api-token", namespace = kubernetes_namespace_v1.cert_manager.metadata[0].name }
    spec = {
      refreshInterval = "1h"
      secretStoreRef  = { name = "vault-secret-store", kind = "ClusterSecretStore" }
      target          = { name = "cloudflare-api-token", creationPolicy = "Owner" }
      data = [{
        secretKey = "api-token"
        remoteRef = { key = "minerva/apps/cert-manager", property = "api-token" }
      }]
    }
  })

  depends_on = [kubectl_manifest.vault_secret_store]
}

# No account email: Let's Encrypt no longer sends expiry mail.
resource "kubectl_manifest" "letsencrypt_prod" {
  yaml_body = yamlencode({
    apiVersion = "cert-manager.io/v1"
    kind       = "ClusterIssuer"
    metadata   = { name = "letsencrypt-prod" }
    spec = {
      acme = {
        server              = "https://acme-v02.api.letsencrypt.org/directory"
        privateKeySecretRef = { name = "letsencrypt-prod-account-key" }
        solvers = [{
          dns01    = { cloudflare = { apiTokenSecretRef = { name = "cloudflare-api-token", key = "api-token" } } }
          selector = { dnsZones = ["lippok.dev"] }
        }]
      }
    }
  })

  depends_on = [helm_release.cert_manager]
}
