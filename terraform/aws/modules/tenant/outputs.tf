output "role_arn" {
  description = "Put into the tenant's Helm values as serviceAccount.roleArn."
  value       = aws_iam_role.tenant.arn
}

output "kms_key_arn" {
  value = aws_kms_key.tenant.arn
}

output "bucket" {
  value = aws_s3_bucket.tenant.id
}

output "data_key_secret" {
  description = "Put into the tenant's Helm values as externalSecrets.remoteKey."
  value       = aws_secretsmanager_secret.data_key.name
}
