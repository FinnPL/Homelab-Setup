output "kubeconfig" {
  description = "Kubernetes config for accessing the cluster"
  value       = talos_cluster_kubeconfig.this.kubeconfig_raw
  sensitive   = true
}

output "talosconfig" {
  description = "Talos client configuration for talosctl"
  value       = data.talos_client_configuration.this.talos_config
  sensitive   = true
}

output "kubernetes_ca_certificate" {
  description = "Kubernetes API CA (PEM), published as inventory/trust/minerva-k8s-ca.crt"
  value       = nonsensitive(base64decode(talos_machine_secrets.this.machine_secrets.certs.k8s.cert))
}

output "talos_ca_certificate" {
  description = "Talos API CA (PEM), published as inventory/trust/minerva-talos-ca.crt"
  value       = nonsensitive(base64decode(talos_machine_secrets.this.client_configuration.ca_certificate))
}
