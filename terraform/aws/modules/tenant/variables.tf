variable "name" {
  type = string
}

variable "tenant_id" {
  type = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,30}$", var.tenant_id))
    error_message = "tenant_id must be lowercase letters, digits and dashes (it becomes a namespace and bucket name)."
  }
}

variable "tier" {
  type = string
}

variable "oidc_provider_arn" {
  description = "EKS IRSA OIDC provider ARN."
  type        = string
}

variable "oidc_provider" {
  description = "EKS IRSA OIDC provider URL without https://."
  type        = string
}
