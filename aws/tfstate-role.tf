# State access for every Terraform layer in CI, through Vault aws/creds/tfstate.
resource "aws_iam_role" "tfstate" {
  name               = "homelab-tfstate"
  description        = "Terraform S3 state access, assumed by Vault aws/ engine"
  assume_role_policy = data.aws_iam_policy_document.assumed_by_vault_engine.json
}

data "aws_iam_policy_document" "tfstate_bucket_rw" {
  statement {
    actions   = ["s3:ListBucket", "s3:GetBucketVersioning"]
    resources = [aws_s3_bucket.tfstate.arn]
  }

  statement {
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.tfstate.arn}/*"]
  }
}

resource "aws_iam_role_policy" "tfstate_bucket_rw" {
  name   = "tfstate-bucket-rw"
  role   = aws_iam_role.tfstate.name
  policy = data.aws_iam_policy_document.tfstate_bucket_rw.json
}

resource "aws_iam_role_policies_exclusive" "tfstate" {
  role_name    = aws_iam_role.tfstate.name
  policy_names = [aws_iam_role_policy.tfstate_bucket_rw.name]
}

resource "aws_iam_role_policy_attachments_exclusive" "tfstate" {
  role_name   = aws_iam_role.tfstate.name
  policy_arns = []
}

import {
  to = aws_iam_role.tfstate
  id = "homelab-tfstate"
}

import {
  to = aws_iam_role_policy.tfstate_bucket_rw
  id = "homelab-tfstate:tfstate-bucket-rw"
}

import {
  to = aws_iam_role_policies_exclusive.tfstate
  id = "homelab-tfstate"
}

import {
  to = aws_iam_role_policy_attachments_exclusive.tfstate
  id = "homelab-tfstate"
}
