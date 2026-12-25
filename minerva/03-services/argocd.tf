# The Prometheus Operator CRDs before anything else: Cilium's ServiceMonitors (cilium.tf) and every
# chart below need them, and charts/kube-prometheus-stack only brings them once ArgoCD runs it.
resource "helm_release" "prometheus_operator_crds" {
  name       = "prometheus-operator-crds"
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "prometheus-operator-crds"
  version    = "33.0.2"
  namespace  = "kube-system"

  # The CRDs stay when this goes.
  values = [yamlencode({ crds = { annotations = { "helm.sh/resource-policy" = "keep" } } })]
}

resource "kubernetes_namespace_v1" "argocd" {
  metadata {
    name = "argocd"
  }
}

resource "helm_release" "argocd" {
  name       = "argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argo-cd"
  version    = "10.20.13"
  namespace  = kubernetes_namespace_v1.argocd.metadata[0].name
  timeout    = 600

  values = [
    yamlencode({
      global = {
        logging = { level = "warn" }
        # Replaced by charts/network-policies
        networkPolicy = { create = false }
      }
      dex           = { enabled = false }
      notifications = { enabled = false }
      configs       = { cm = { "admin.enabled" = false } }

      # Kyverno wants limits even on what is switched off.
      server = {
        replicas = 0
        resources = {
          requests = { cpu = "10m", memory = "64Mi" }
          limits   = { memory = "128Mi" }
        }
      }
      controller = {
        resources = {
          requests = { cpu = "100m", memory = "512Mi" }
          limits   = { memory = "2Gi" }
        }
        metrics = {
          enabled = true
          serviceMonitor = {
            enabled          = true
            additionalLabels = { release = "kube-prometheus-stack" }
          }
        }
      }
      repoServer = {
        resources = {
          requests = { cpu = "50m", memory = "128Mi" }
          limits   = { memory = "1Gi" }
        }
      }
      applicationSet = {
        resources = {
          requests = { cpu = "10m", memory = "64Mi" }
          limits   = { memory = "128Mi" }
        }
      }
      redis = {
        resources = {
          requests = { cpu = "10m", memory = "32Mi" }
          limits   = { memory = "128Mi" }
        }
      }
      redisSecretInit = {
        resources = {
          requests = { cpu = "10m", memory = "32Mi" }
          limits   = { memory = "64Mi" }
        }
      }
    })
  ]

  depends_on = [helm_release.cilium, helm_release.prometheus_operator_crds]
}

resource "kubectl_manifest" "argocd_default_project" {
  yaml_body = yamlencode({
    apiVersion = "argoproj.io/v1alpha1"
    kind       = "AppProject"
    metadata   = { name = "default", namespace = kubernetes_namespace_v1.argocd.metadata[0].name }
    spec = {
      sourceRepos              = ["https://github.com/FinnPL/Homelab-Setup.git"]
      destinations             = [{ server = "https://kubernetes.default.svc", namespace = "*" }]
      clusterResourceWhitelist = [{ group = "*", kind = "*" }]
    }
  })

  depends_on = [helm_release.argocd]
}

# Everything else follows from minerva/root.
resource "kubectl_manifest" "argocd_root_app" {
  yaml_body = yamlencode({
    apiVersion = "argoproj.io/v1alpha1"
    kind       = "Application"
    metadata   = { name = "root", namespace = kubernetes_namespace_v1.argocd.metadata[0].name }
    spec = {
      project = "default"
      source = {
        repoURL        = "https://github.com/FinnPL/Homelab-Setup.git"
        targetRevision = "main"
        path           = "minerva/root"
      }
      destination = { server = "https://kubernetes.default.svc", namespace = "argocd" }
      syncPolicy  = { automated = { prune = true, selfHeal = true } }
    }
  })

  depends_on = [kubectl_manifest.argocd_default_project]
}
