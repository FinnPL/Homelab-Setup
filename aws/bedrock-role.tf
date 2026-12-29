# claude-eu (NixOS-Configuration, modules/home-manager/claude-eu.nix) through Vault aws/creds/bedrock.
# The models and EU regions below must match the pins and the routing check there.
# TODO: manage the account's data retention mode (`none`) here once hashicorp/terraform-provider-aws#50201
locals {
  bedrock_models       = ["claude-opus-4-6-v1", "claude-sonnet-4-6", "claude-haiku-4-5-20251001-v1:0"]
  bedrock_eu_regions   = ["eu-central-1", "eu-north-1", "eu-south-1", "eu-south-2", "eu-west-1", "eu-west-3"]
  bedrock_profile_arns = [for m in local.bedrock_models : "arn:aws:bedrock:${var.region}:${data.aws_caller_identity.current.account_id}:inference-profile/eu.anthropic.${m}"]
}

data "aws_caller_identity" "current" {}

resource "aws_iam_role" "bedrock" {
  name               = "homelab-bedrock"
  description        = "claude-eu: Bedrock eu. profiles, ZDR models only; assumed by Vault aws/creds/bedrock"
  assume_role_policy = data.aws_iam_policy_document.assumed_by_vault_engine.json
}

data "aws_iam_policy_document" "bedrock" {
  statement {
    sid       = "InvokeEuProfiles"
    actions   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream", "bedrock:GetInferenceProfile"]
    resources = local.bedrock_profile_arns
  }

  statement {
    sid       = "InvokeModelsOnlyThroughEuProfiles"
    actions   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = flatten([for r in local.bedrock_eu_regions : [for m in local.bedrock_models : "arn:aws:bedrock:${r}::foundation-model/anthropic.${m}"]])

    condition {
      test     = "StringEquals"
      variable = "bedrock:InferenceProfileArn"
      values   = local.bedrock_profile_arns
    }
  }

  statement {
    sid       = "ListProfiles"
    actions   = ["bedrock:ListInferenceProfiles"]
    resources = ["*"]
  }

  statement {
    sid       = "ReadRetentionAndLogging"
    actions   = ["bedrock:GetAccountDataRetention", "bedrock:GetModelInvocationLoggingConfiguration"]
    resources = ["*"]
  }

  statement {
    sid       = "FirstUseSubscription"
    actions   = ["aws-marketplace:ViewSubscriptions", "aws-marketplace:Subscribe"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:CalledViaLast"
      values   = ["bedrock.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "bedrock" {
  name   = "bedrock-eu-zdr"
  role   = aws_iam_role.bedrock.name
  policy = data.aws_iam_policy_document.bedrock.json
}

resource "aws_iam_role_policies_exclusive" "bedrock" {
  role_name    = aws_iam_role.bedrock.name
  policy_names = [aws_iam_role_policy.bedrock.name]
}

resource "aws_iam_role_policy_attachments_exclusive" "bedrock" {
  role_name   = aws_iam_role.bedrock.name
  policy_arns = []
}

import {
  to = aws_iam_role.bedrock
  id = "homelab-bedrock"
}

import {
  to = aws_iam_role_policy.bedrock
  id = "homelab-bedrock:bedrock-eu-zdr"
}

import {
  to = aws_iam_role_policies_exclusive.bedrock
  id = "homelab-bedrock"
}

import {
  to = aws_iam_role_policy_attachments_exclusive.bedrock
  id = "homelab-bedrock"
}
