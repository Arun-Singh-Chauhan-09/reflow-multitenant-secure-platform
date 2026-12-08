# Cloudflare in front of every tenant: DNS, strict TLS, WAF and rate limiting.
# Kept in its own root module so a DNS/WAF change never plans against the cluster.

terraform {
  required_version = ">= 1.6"
  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.30"
    }
  }
}

provider "cloudflare" {
  # Reads CLOUDFLARE_API_TOKEN from the environment. Scope the token to this
  # one zone with Zone:DNS:Edit, Zone:Zone Settings:Edit and Zone:WAF:Edit.
}

variable "zone_id" {
  type = string
}

variable "domain" {
  description = "e.g. reflow.example — tenants become <tenant>.reflow.example"
  type        = string
}

variable "origin_hostname" {
  description = "The AWS load balancer hostname in front of ingress-nginx."
  type        = string
}

variable "tenants" {
  type    = set(string)
  default = ["acme", "globex"]
}

variable "requests_per_minute_per_ip" {
  description = "Per-client limit. Protects every tenant from one noisy client."
  type        = number
  default     = 600
}

# --- DNS: one proxied record per tenant (origin IP stays hidden) ----------------
resource "cloudflare_record" "tenant" {
  for_each = var.tenants

  zone_id = var.zone_id
  name    = each.key
  type    = "CNAME"
  content = var.origin_hostname
  proxied = true
  comment = "tenant ${each.key} — managed by Terraform"
}

# --- TLS -------------------------------------------------------------------------------
resource "cloudflare_zone_settings_override" "security" {
  zone_id = var.zone_id

  settings {
    ssl                      = "strict" # Cloudflare -> origin is also TLS with a valid cert
    min_tls_version          = "1.2"
    tls_1_3                  = "on"
    always_use_https         = "on"
    automatic_https_rewrites = "on"
    security_header {
      enabled            = true
      max_age            = 31536000
      include_subdomains = true
      nosniff            = true
    }
  }
}

# --- WAF custom rules --------------------------------------------------------------------
resource "cloudflare_ruleset" "waf_custom" {
  zone_id = var.zone_id
  name    = "reflow-custom-waf"
  kind    = "zone"
  phase   = "http_request_firewall_custom"

  rules {
    description = "Only the public API path is reachable from the internet"
    expression  = "not starts_with(http.request.uri.path, \"/events\")"
    action      = "block"
    enabled     = true
  }

  rules {
    description = "Only the methods the API uses"
    expression  = "not http.request.method in {\"GET\" \"POST\"}"
    action      = "block"
    enabled     = true
  }

  rules {
    description = "Every request must name a tenant"
    expression  = "not any(len(http.request.headers[\"x-tenant-id\"][*]) > 0)"
    action      = "block"
    enabled     = true
  }
}

# --- Rate limiting ------------------------------------------------------------------------
# Note: the Free plan only allows a 10-second period and timeout. The values below
# need a paid plan; on Free, use period = 10 and mitigation_timeout = 10.
resource "cloudflare_ruleset" "rate_limit" {
  zone_id = var.zone_id
  name    = "reflow-rate-limit"
  kind    = "zone"
  phase   = "http_ratelimit"

  rules {
    description = "Per-IP request limit"
    expression  = "starts_with(http.request.uri.path, \"/events\")"
    action      = "block"
    enabled     = true

    ratelimit {
      characteristics     = ["cf.colo.id", "ip.src"]
      period              = 60
      requests_per_period = var.requests_per_minute_per_ip
      mitigation_timeout  = 60
    }
  }
}

output "tenant_hostnames" {
  value = { for t in var.tenants : t => "${t}.${var.domain}" }
}
