# One Terraform root for both environments. QA and prod differ only in the
# credentials (which account), the backend config, and the tfvars file:
#
#   terraform init -reconfigure -backend-config=envs/qa.backend.hcl   (or prod)
#   terraform plan -var-file=envs/qa.tfvars                           (or prod)

terraform {
  required_version = ">= 1.17"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Partial backend config: the settings live in envs/<env>.backend.hcl and are
  # supplied at init time. Backend blocks can't use variables, because the
  # backend is set up before any variables are evaluated. The bucket is created
  # by terraform/bootstrap/<env>.
  backend "s3" {}
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}
