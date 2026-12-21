# The cluster CAs are public. This checks that the published copies still match, and prints them for updating:
#   terraform output -raw kubernetes_ca_certificate > ../../inventory/trust/vieta-k8s-ca.crt
#   terraform output -raw talos_ca_certificate      > ../../inventory/trust/vieta-talos-ca.crt
locals {
  kubernetes_ca = base64decode(talos_machine_secrets.this.machine_secrets.certs.k8s.cert)
  talos_ca      = base64decode(talos_machine_secrets.this.client_configuration.ca_certificate)
}

output "kubernetes_ca_certificate" {
  description = "Kubernetes API CA (PEM), published as inventory/trust/vieta-k8s-ca.crt"
  value       = nonsensitive(local.kubernetes_ca)
}

output "talos_ca_certificate" {
  description = "Talos API CA (PEM), published as inventory/trust/vieta-talos-ca.crt"
  value       = nonsensitive(local.talos_ca)
}

check "published_cluster_cas" {
  assert {
    condition     = trimspace(file("${path.module}/../../inventory/trust/vieta-k8s-ca.crt")) == trimspace(local.kubernetes_ca)
    error_message = "inventory/trust/vieta-k8s-ca.crt differs from the cluster's Kubernetes CA; update it from `terraform output -raw kubernetes_ca_certificate`."
  }
  assert {
    condition     = trimspace(file("${path.module}/../../inventory/trust/vieta-talos-ca.crt")) == trimspace(local.talos_ca)
    error_message = "inventory/trust/vieta-talos-ca.crt differs from the Talos CA; update it from `terraform output -raw talos_ca_certificate`."
  }
}
