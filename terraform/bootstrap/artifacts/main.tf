# Run locally, once, by a human with SSO admin access to the ARTIFACTS account.

terraform {
  required_version = ">= 1.17"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"
  # Hard-coded profile on purpose: makes it hard to bootstrap the wrong account.
  profile = "lab-artifacts"

  default_tags {
    tags = {
      Project     = "lab-k8s"
      Environment = "artifacts"
      ManagedBy   = "terraform-bootstrap"
    }
  }
}

module "bootstrap" {
  source = "../module"
}

output "account_id" { value = module.bootstrap.account_id }
output "state_bucket" { value = module.bootstrap.state_bucket }
