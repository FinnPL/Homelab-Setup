
# The mount is TF-managed but `aws/config/root` is written once by hand so the engine's IAM key never enters Terraform state.
# The IAM user behind that key and the roles below are in aws/.
data "terraform_remote_state" "aws" {
  backend = "s3"

  config = {
    bucket = "finnpl-homelab-tfstate-1766068376"
    key    = "00-global/terraform.tfstate"
    region = "eu-central-1"
  }
}

resource "vault_mount" "aws" {
  path        = "aws"
  type        = "aws"
  description = "STS credentials for the S3 Terraform state backend and Bedrock"
}

resource "vault_aws_secret_backend_role" "tfstate" {
  backend         = vault_mount.aws.path
  name            = "tfstate"
  credential_type = "assumed_role"
  role_arns       = [data.terraform_remote_state.aws.outputs.tfstate_role_arn]

  default_sts_ttl = 3600
  max_sts_ttl     = 3600
}

# claude-eu on the admin machines.
resource "vault_aws_secret_backend_role" "bedrock" {
  backend         = vault_mount.aws.path
  name            = "bedrock"
  credential_type = "assumed_role"
  role_arns       = [data.terraform_remote_state.aws.outputs.bedrock_role_arn]

  default_sts_ttl = 3600
  max_sts_ttl     = 3600
}

import {
  to = vault_aws_secret_backend_role.bedrock
  id = "aws/roles/bedrock"
}

resource "vault_policy" "aws_tfstate" {
  name = "aws-tfstate"

  policy = <<-EOT
    path "aws/creds/${vault_aws_secret_backend_role.tfstate.name}" {
      capabilities = ["read"]
    }
  EOT
}
