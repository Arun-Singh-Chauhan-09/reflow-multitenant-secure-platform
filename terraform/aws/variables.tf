variable "region" {
  description = "AWS region. eu-central-1 keeps EU customer data in Frankfurt."
  type        = string
  default     = "eu-central-1"
}

variable "name" {
  description = "Prefix for every resource name."
  type        = string
  default     = "reflow-demo"
}

variable "kubernetes_version" {
  description = "EKS version. Check `aws eks describe-cluster-versions` and stay on one in standard support."
  type        = string
  default     = "1.34"
}

variable "vpc_cidr" {
  type    = string
  default = "10.40.0.0/16"
}

variable "admin_cidrs" {
  description = "Networks allowed to reach the public EKS API endpoint (your office / VPN)."
  type        = list(string)
  default     = []
}

variable "tenants" {
  description = "One entry per customer. Mirrors tenants/*.yaml in the repo root."
  type = map(object({
    tier = string
  }))
  default = {
    acme   = { tier = "enterprise" }
    globex = { tier = "standard" }
  }

  validation {
    condition     = alltrue([for t in values(var.tenants) : contains(["standard", "enterprise"], t.tier)])
    error_message = "tier must be standard or enterprise."
  }
}

variable "alert_email" {
  description = "Where GuardDuty high-severity findings are sent (via SNS)."
  type        = string
  default     = ""
}

variable "db_multi_az" {
  description = "Standby in a second AZ. Doubles DB cost; turn on for production."
  type        = bool
  default     = false
}
