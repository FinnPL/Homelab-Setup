# The IAM user behind Vault's aws/ engine. Its access key is written to aws/config/root by hand and rotated by Vault, so it never enters this state. The roles it may assume bound everything Vault can hand out.
#trivy:ignore:AWS-0143
resource "aws_iam_user" "vault_engine" {
  name = "vault-aws-engine"
}

data "aws_iam_policy_document" "vault_engine" {
  statement {
    sid       = "AssumeStateRole"
    actions   = ["sts:AssumeRole"]
    resources = [aws_iam_role.tfstate.arn]
  }

  statement {
    sid       = "SelfRotate"
    actions   = ["iam:GetUser", "iam:CreateAccessKey", "iam:DeleteAccessKey"]
    resources = [aws_iam_user.vault_engine.arn]
  }
}

resource "aws_iam_user_policy" "vault_engine" {
  name   = "vault-engine-assume-and-rotate"
  user   = aws_iam_user.vault_engine.name
  policy = data.aws_iam_policy_document.vault_engine.json
}

data "aws_iam_policy_document" "vault_engine_bedrock" {
  statement {
    sid       = "AssumeBedrockRole"
    actions   = ["sts:AssumeRole"]
    resources = [aws_iam_role.bedrock.arn]
  }
}

resource "aws_iam_user_policy" "vault_engine_bedrock" {
  name   = "assume-homelab-bedrock"
  user   = aws_iam_user.vault_engine.name
  policy = data.aws_iam_policy_document.vault_engine_bedrock.json
}

resource "aws_iam_user_policies_exclusive" "vault_engine" {
  user_name    = aws_iam_user.vault_engine.name
  policy_names = [aws_iam_user_policy.vault_engine.name, aws_iam_user_policy.vault_engine_bedrock.name]
}

resource "aws_iam_user_policy_attachments_exclusive" "vault_engine" {
  user_name   = aws_iam_user.vault_engine.name
  policy_arns = []
}

data "aws_iam_policy_document" "assumed_by_vault_engine" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "AWS"
      identifiers = [aws_iam_user.vault_engine.arn]
    }
  }
}

import {
  to = aws_iam_user.vault_engine
  id = "vault-aws-engine"
}

import {
  to = aws_iam_user_policy.vault_engine
  id = "vault-aws-engine:vault-engine-assume-and-rotate"
}

import {
  to = aws_iam_user_policy.vault_engine_bedrock
  id = "vault-aws-engine:assume-homelab-bedrock"
}

import {
  to = aws_iam_user_policies_exclusive.vault_engine
  id = "vault-aws-engine"
}

import {
  to = aws_iam_user_policy_attachments_exclusive.vault_engine
  id = "vault-aws-engine"
}
