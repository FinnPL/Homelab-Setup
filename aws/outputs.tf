output "tfstate_role_arn" {
  description = "Role behind Vault aws/creds/tfstate"
  value       = aws_iam_role.tfstate.arn
}

output "bedrock_role_arn" {
  description = "Role behind Vault aws/creds/bedrock"
  value       = aws_iam_role.bedrock.arn
}
