terraform {
  required_version = ">= 1.6"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }

  # Remote state with locking. Create the bucket once, then uncomment.
  # backend "s3" {
  #   bucket       = "reflow-demo-tfstate"
  #   key          = "platform/terraform.tfstate"
  #   region       = "eu-central-1"
  #   encrypt      = true
  #   use_lockfile = true
  # }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      project    = "reflow-multitenant-secure-platform"
      managed_by = "terraform"
    }
  }
}
