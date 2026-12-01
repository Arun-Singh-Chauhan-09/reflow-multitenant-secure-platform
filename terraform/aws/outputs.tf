output "cluster_name" {
  value = module.eks.cluster_name
}

output "configure_kubectl" {
  value = "aws eks update-kubeconfig --region ${var.region} --name ${module.eks.cluster_name}"
}

output "tenants" {
  description = "Per-tenant values to paste into the Helm values (roleArn, remoteKey)."
  value = {
    for id, t in module.tenant : id => {
      role_arn        = t.role_arn
      kms_key_arn     = t.kms_key_arn
      bucket          = t.bucket
      data_key_secret = t.data_key_secret
    }
  }
}

output "db_endpoint" {
  value = aws_db_instance.postgres.endpoint
}

output "security_alerts_topic" {
  value = aws_sns_topic.security_alerts.arn
}
