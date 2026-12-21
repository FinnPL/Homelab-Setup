locals {
  github_issuer = "https://token.actions.githubusercontent.com"
  subject       = "repo:${var.github_repository}:environment:%s"
}

# Runners that join the tailnet to reach the homelab: _terraform-layer.yaml and vieta job of ssh-cert-converge.yaml.
resource "tailscale_federated_identity" "vieta" {
  description = "GitHub Actions vieta environment"
  issuer      = local.github_issuer
  subject     = format(local.subject, "vieta")
  scopes      = ["auth_keys"]
  tags        = ["tag:ci"]
}

# fplnet-deploy.yaml and the fplnet job of ssh-cert-converge.yaml, to reach gw1-aah1 on the Vieta LAN.
resource "tailscale_federated_identity" "fplnet" {
  description = "GitHub Actions fplnet environment"
  issuer      = local.github_issuer
  subject     = format(local.subject, "fplnet")
  scopes      = ["auth_keys"]
  tags        = ["tag:ci"]
}

# minerva-deploy.yaml, to reach Minerva's Proxmox API.
resource "tailscale_federated_identity" "minerva" {
  description = "GitHub Actions minerva environment"
  issuer      = local.github_issuer
  subject     = format(local.subject, "minerva")
  scopes      = ["auth_keys"]
  tags        = ["tag:ci"]
}

# The k8s operator mints a key per device continuously, so it needs a standing credential.
resource "tailscale_oauth_client" "vieta_operator" {
  description = "Vieta tailscale-operator"
  scopes      = ["auth_keys", "devices:core"]
  tags        = ["tag:vieta-k8s"]
}

# Handed to the operator through Vault kv -> ESO
resource "vault_kv_secret_v2" "operator_oauth" {
  mount = "kv"
  name  = "apps/tailscale"

  data_json = jsonencode({
    oauth-client-id = tailscale_oauth_client.vieta_operator.id
    oauth-secret    = tailscale_oauth_client.vieta_operator.key
  })
}

resource "tailscale_oauth_client" "minerva_operator" {
  description = "Minerva tailscale-operator"
  scopes      = ["auth_keys", "devices:core"]
  tags        = ["tag:minerva-k8s"]
}

resource "vault_kv_secret_v2" "minerva_operator_oauth" {
  mount = "kv"
  name  = "minerva/apps/tailscale"

  data_json = jsonencode({
    oauth-client-id = tailscale_oauth_client.minerva_operator.id
    oauth-secret    = tailscale_oauth_client.minerva_operator.key
  })
}

output "federated_identity_client_ids" {
  description = "Set these as repo variables so the workflows can authenticate"
  value = {
    vieta   = tailscale_federated_identity.vieta.id
    fplnet  = tailscale_federated_identity.fplnet.id
    minerva = tailscale_federated_identity.minerva.id
  }
}
