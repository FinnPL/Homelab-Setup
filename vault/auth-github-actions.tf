resource "vault_jwt_auth_backend" "github_actions" {
  path               = "github-actions"
  description        = "GitHub Actions OIDC (one role per workflow)"
  oidc_discovery_url = "https://token.actions.githubusercontent.com"
  bound_issuer       = "https://token.actions.githubusercontent.com"
}

# Roles bound to a workflow on refs/heads/main carry the apply/deploy rights.
# The *-plan roles match any ref (PRs) and only read what a plan needs.

# Self-manages this vault TF config from CI.
resource "vault_jwt_auth_backend_role" "vault_deploy" {
  backend         = vault_jwt_auth_backend.github_actions.path
  role_name       = "vault-deploy"
  role_type       = "jwt"
  user_claim      = "job_workflow_ref"
  bound_audiences = [var.vault_address]

  bound_claims = {
    repository       = var.github_repository
    job_workflow_ref = "${var.github_repository}/.github/workflows/vault-deploy.yaml@refs/heads/main"
    environment      = "vault"
  }

  token_policies = [vault_policy.vault_deploy.name, vault_policy.aws_tfstate.name]
  token_type     = "service"
  token_ttl      = 1200
  token_max_ttl  = 1200
}

resource "vault_jwt_auth_backend_role" "tailscale_deploy" {
  backend         = vault_jwt_auth_backend.github_actions.path
  role_name       = "tailscale-deploy"
  role_type       = "jwt"
  user_claim      = "job_workflow_ref"
  bound_audiences = [var.vault_address]

  bound_claims = {
    repository       = var.github_repository
    job_workflow_ref = "${var.github_repository}/.github/workflows/tailscale-deploy.yaml@refs/heads/main"
    environment      = "tailscale"
  }

  token_policies = [vault_policy.aws_tfstate.name, vault_policy.tailscale.name]
  token_type     = "service"
  token_ttl      = 1200
  token_max_ttl  = 1200
}

resource "vault_jwt_auth_backend_role" "tailscale_plan" {
  backend         = vault_jwt_auth_backend.github_actions.path
  role_name       = "tailscale-plan"
  role_type       = "jwt"
  user_claim      = "job_workflow_ref"
  bound_audiences = [var.vault_address]

  bound_claims_type = "glob"
  bound_claims = {
    repository       = var.github_repository
    job_workflow_ref = "${var.github_repository}/.github/workflows/tailscale-deploy.yaml@*"
    environment      = "tailscale"
  }

  token_policies = [vault_policy.aws_tfstate.name, vault_policy.tailscale_plan.name]
  token_type     = "service"
  token_ttl      = 1200
  token_max_ttl  = 1200
}

resource "vault_jwt_auth_backend_role" "vieta_layers" {
  backend         = vault_jwt_auth_backend.github_actions.path
  role_name       = "vieta-layers"
  role_type       = "jwt"
  user_claim      = "job_workflow_ref"
  bound_audiences = [var.vault_address]

  bound_claims = {
    repository       = var.github_repository
    job_workflow_ref = "${var.github_repository}/.github/workflows/_terraform-layer.yaml@refs/heads/main"
    environment      = "vieta"
  }

  token_policies = [
    vault_policy.aws_tfstate.name,
    vault_policy.vieta.name,
    vault_policy.vieta_ssh.name,
    vault_policy.cluster_certs["admin"].name,
  ]
  token_type    = "service"
  token_ttl     = 1200
  token_max_ttl = 1200
}

resource "vault_jwt_auth_backend_role" "vieta_layers_plan" {
  backend         = vault_jwt_auth_backend.github_actions.path
  role_name       = "vieta-layers-plan"
  role_type       = "jwt"
  user_claim      = "job_workflow_ref"
  bound_audiences = [var.vault_address]

  bound_claims_type = "glob"
  bound_claims = {
    repository       = var.github_repository
    job_workflow_ref = "${var.github_repository}/.github/workflows/_terraform-layer.yaml@*"
    environment      = "vieta"
  }

  token_policies = [
    vault_policy.aws_tfstate.name,
    vault_policy.vieta.name,
    vault_policy.cluster_certs["reader"].name,
  ]
  token_type    = "service"
  token_ttl     = 1200
  token_max_ttl = 1200
}

# Weekly host-certificate renewal
resource "vault_jwt_auth_backend_role" "vieta_ssh_converge" {
  backend         = vault_jwt_auth_backend.github_actions.path
  role_name       = "vieta-ssh-converge"
  role_type       = "jwt"
  user_claim      = "job_workflow_ref"
  bound_audiences = [var.vault_address]

  bound_claims = {
    repository       = var.github_repository
    job_workflow_ref = "${var.github_repository}/.github/workflows/ssh-cert-converge.yaml@refs/heads/main"
    environment      = "vieta"
  }

  token_policies = [vault_policy.vieta_ssh.name]
  token_type     = "service"
  token_ttl      = 1200
  token_max_ttl  = 1200
}

# Configures the CM4 time server ntp1-aah1 with Ansible (ntp1-deploy.yaml)
resource "vault_jwt_auth_backend_role" "ntp1_deploy" {
  backend         = vault_jwt_auth_backend.github_actions.path
  role_name       = "ntp1-deploy"
  role_type       = "jwt"
  user_claim      = "job_workflow_ref"
  bound_audiences = [var.vault_address]

  bound_claims = {
    repository       = var.github_repository
    job_workflow_ref = "${var.github_repository}/.github/workflows/ntp1-deploy.yaml@refs/heads/main"
    environment      = "vieta"
  }

  token_policies = [vault_policy.vieta_ssh.name]
  token_type     = "service"
  token_ttl      = 1200
  token_max_ttl  = 1200
}

# Weekly host-certificate renewal for the OCI VM (ssh-cert-converge.yaml, job edge).
resource "vault_jwt_auth_backend_role" "edge_ssh_converge" {
  backend         = vault_jwt_auth_backend.github_actions.path
  role_name       = "edge-ssh-converge"
  role_type       = "jwt"
  user_claim      = "job_workflow_ref"
  bound_audiences = [var.vault_address]

  bound_claims = {
    repository       = var.github_repository
    job_workflow_ref = "${var.github_repository}/.github/workflows/ssh-cert-converge.yaml@refs/heads/main"
    environment      = "cloud-edge"
  }

  token_policies = [vault_policy.cloud_edge_ssh.name]
  token_type     = "service"
  token_ttl      = 1200
  token_max_ttl  = 1200
}

resource "vault_jwt_auth_backend_role" "fplnet_ssh_converge" {
  backend         = vault_jwt_auth_backend.github_actions.path
  role_name       = "fplnet-ssh-converge"
  role_type       = "jwt"
  user_claim      = "job_workflow_ref"
  bound_audiences = [var.vault_address]

  bound_claims = {
    repository       = var.github_repository
    job_workflow_ref = "${var.github_repository}/.github/workflows/ssh-cert-converge.yaml@refs/heads/main"
    environment      = "fplnet"
  }

  token_policies = [vault_policy.fplnet_ssh.name, vault_policy.fplnet_ssh_host.name]
  token_type     = "service"
  token_ttl      = 1200
  token_max_ttl  = 1200
}

resource "vault_jwt_auth_backend_role" "minerva" {
  backend         = vault_jwt_auth_backend.github_actions.path
  role_name       = "minerva"
  role_type       = "jwt"
  user_claim      = "job_workflow_ref"
  bound_audiences = [var.vault_address]

  # Both workflows while #1165 moves Minerva onto _terraform-layer.yaml; #1165 then narrows this to it
  bound_claims = {
    repository       = var.github_repository
    job_workflow_ref = "${var.github_repository}/.github/workflows/minerva-deploy.yaml@refs/heads/main,${var.github_repository}/.github/workflows/_terraform-layer.yaml@refs/heads/main"
    environment      = "minerva"
  }

  token_policies = [vault_policy.aws_tfstate.name, vault_policy.minerva.name, vault_policy.minerva_cluster_certs["admin"].name]
  token_type     = "service"
  token_ttl      = 1200
  token_max_ttl  = 1200
}

resource "vault_jwt_auth_backend_role" "minerva_plan" {
  backend         = vault_jwt_auth_backend.github_actions.path
  role_name       = "minerva-plan"
  role_type       = "jwt"
  user_claim      = "job_workflow_ref"
  bound_audiences = [var.vault_address]

  bound_claims_type = "glob"
  # Both workflows while #1165 moves Minerva onto _terraform-layer.yaml; #1165 then narrows this to it
  bound_claims = {
    repository       = var.github_repository
    job_workflow_ref = "${var.github_repository}/.github/workflows/minerva-deploy.yaml@*,${var.github_repository}/.github/workflows/_terraform-layer.yaml@*"
    environment      = "minerva"
  }

  token_policies = [vault_policy.aws_tfstate.name, vault_policy.minerva.name, vault_policy.minerva_cluster_certs["reader"].name]
  token_type     = "service"
  token_ttl      = 1200
  token_max_ttl  = 1200
}

resource "vault_jwt_auth_backend_role" "fplnet_deploy" {
  backend         = vault_jwt_auth_backend.github_actions.path
  role_name       = "fplnet-deploy"
  role_type       = "jwt"
  user_claim      = "job_workflow_ref"
  bound_audiences = [var.vault_address]

  bound_claims = {
    repository       = var.github_repository
    job_workflow_ref = "${var.github_repository}/.github/workflows/fplnet-deploy.yaml@refs/heads/main"
    environment      = "fplnet"
  }

  token_policies = [vault_policy.aws_tfstate.name, vault_policy.fplnet.name, vault_policy.fplnet_ssh.name]
  token_type     = "service"
  token_ttl      = 1200
  token_max_ttl  = 1200
}

resource "vault_jwt_auth_backend_role" "fplnet_plan" {
  backend         = vault_jwt_auth_backend.github_actions.path
  role_name       = "fplnet-plan"
  role_type       = "jwt"
  user_claim      = "job_workflow_ref"
  bound_audiences = [var.vault_address]

  bound_claims_type = "glob"
  bound_claims = {
    repository       = var.github_repository
    job_workflow_ref = "${var.github_repository}/.github/workflows/fplnet-deploy.yaml@*"
    environment      = "fplnet"
  }

  token_policies = [vault_policy.aws_tfstate.name, vault_policy.fplnet_plan.name]
  token_type     = "service"
  token_ttl      = 1200
  token_max_ttl  = 1200
}
