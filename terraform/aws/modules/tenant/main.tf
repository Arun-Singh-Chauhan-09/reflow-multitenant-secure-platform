# Everything one tenant owns in AWS. Nothing here is shared with another tenant:
# its own KMS key, its own bucket, its own secret, its own IAM role.

terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}

data "aws_caller_identity" "current" {}

locals {
  full_name       = "${var.name}-${var.tenant_id}"
  namespace       = "tenant-${var.tenant_id}"
  service_account = "tenant-events"
}

# --- Encryption key -----------------------------------------------------------
# Disabling this one key makes this tenant's data unreadable ("crypto-shredding")
# without touching any other tenant. That is drill 02.
resource "aws_kms_key" "tenant" {
  description             = "Data key for tenant ${var.tenant_id}"
  enable_key_rotation     = true
  deletion_window_in_days = 30

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AccountAdministration"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid       = "TenantWorkloadUse"
        Effect    = "Allow"
        Principal = { AWS = aws_iam_role.tenant.arn }
        Action    = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*", "kms:DescribeKey"]
        Resource  = "*"
      }
    ]
  })

  tags = { tenant = var.tenant_id, tier = var.tier }
}

resource "aws_kms_alias" "tenant" {
  name          = "alias/${local.full_name}"
  target_key_id = aws_kms_key.tenant.key_id
}

# --- Data bucket ----------------------------------------------------------------
resource "aws_s3_bucket" "tenant" {
  bucket_prefix = "${local.full_name}-"
  tags          = { tenant = var.tenant_id, tier = var.tier }
}

resource "aws_s3_bucket_public_access_block" "tenant" {
  bucket                  = aws_s3_bucket.tenant.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "tenant" {
  bucket = aws_s3_bucket.tenant.id
  rule {
    object_ownership = "BucketOwnerEnforced" # disables ACLs entirely
  }
}

resource "aws_s3_bucket_versioning" "tenant" {
  bucket = aws_s3_bucket.tenant.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "tenant" {
  bucket = aws_s3_bucket.tenant.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.tenant.arn
    }
    bucket_key_enabled = true # fewer KMS calls = lower cost
  }
}

resource "aws_s3_bucket_policy" "tenant" {
  bucket = aws_s3_bucket.tenant.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [aws_s3_bucket.tenant.arn, "${aws_s3_bucket.tenant.arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
      {
        Sid       = "DenyWrongKmsKey"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.tenant.arn}/*"
        Condition = {
          StringNotEqualsIfExists = {
            "s3:x-amz-server-side-encryption-aws-kms-key-id" = aws_kms_key.tenant.arn
          }
        }
      }
    ]
  })

  depends_on = [aws_s3_bucket_public_access_block.tenant]
}

# --- Application data key, stored encrypted with the tenant's KMS key -----------
# External Secrets syncs it into the tenant namespace as Secret/tenant-key.
# The value itself is set out of band (never in Terraform state):
#   aws secretsmanager put-secret-value --secret-id <name> --secret-string "$(python -c 'from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())')"
resource "aws_secretsmanager_secret" "data_key" {
  name                    = "${var.name}/tenants/${var.tenant_id}/data-key"
  kms_key_id              = aws_kms_key.tenant.arn
  recovery_window_in_days = 7
  tags                    = { tenant = var.tenant_id }
}

# --- IAM role for the tenant's pods (IRSA) -----------------------------------------
resource "aws_iam_role" "tenant" {
  name = "${local.full_name}-workload"

  # Only the tenant-events service account in this tenant's namespace can assume it.
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = var.oidc_provider_arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${var.oidc_provider}:sub" = "system:serviceaccount:${local.namespace}:${local.service_account}"
          "${var.oidc_provider}:aud" = "sts.amazonaws.com"
        }
      }
    }]
  })

  tags = { tenant = var.tenant_id }
}

resource "aws_iam_role_policy" "tenant" {
  name = "own-data-only"
  role = aws_iam_role.tenant.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "OwnBucket"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:ListBucket"]
        Resource = [aws_s3_bucket.tenant.arn, "${aws_s3_bucket.tenant.arn}/*"]
      },
      {
        Sid      = "OwnKey"
        Effect   = "Allow"
        Action   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*"]
        Resource = aws_kms_key.tenant.arn
      },
      {
        Sid      = "OwnSecret"
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = aws_secretsmanager_secret.data_key.arn
      }
    ]
  })
}
