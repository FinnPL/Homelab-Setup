# Minerva's External Secrets logs in with its service-account token.
# Re-sync minerva-sa-pubkey.pem from `kubectl get --raw /openid/v1/jwks` when the cluster is rebuilt.
resource "vault_jwt_auth_backend" "minerva_cluster" {
  path                   = "minerva-cluster"
  description            = "Minerva Kubernetes service-account tokens"
  bound_issuer           = "https://${jsondecode(file("${path.module}/../inventory/minerva.json")).inventory.minerva.hosts.cp1.ipv4}:6443"
  jwt_validation_pubkeys = [chomp(file("${path.module}/minerva-sa-pubkey.pem"))]

  depends_on = [vault_policy.vault_deploy]
}

resource "vault_jwt_auth_backend_role" "minerva_eso" {
  backend         = vault_jwt_auth_backend.minerva_cluster.path
  role_name       = "eso"
  role_type       = "jwt"
  user_claim      = "sub"
  bound_audiences = ["vault"]

  bound_claims = {
    sub = "system:serviceaccount:external-secrets:external-secrets"
  }

  token_policies = [vault_policy.minerva_eso.name]
  token_type     = "service"
  token_ttl      = 600
  token_max_ttl  = 600
}

resource "vault_policy" "minerva_eso" {
  name = "minerva-eso"

  policy = <<-EOT
    path "kv/data/minerva/apps/*" { capabilities = ["read"] }
  EOT
}
