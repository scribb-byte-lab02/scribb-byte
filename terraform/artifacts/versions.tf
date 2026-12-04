# Shared artifacts account: one container registry that every environment pulls from.
#
# Images are built once and pushed here. QA and prod pull the exact same image
# (same digest), so prod never runs anything that wasn't tested in QA.
#
#   terraform init -backend-config=backend.hcl
#   terraform plan            (terraform.tfvars is loaded automatically)

terraform {
  required_version = ">= 1.17"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Settings live in backend.hcl. The bucket is created by terraform/bootstrap/artifacts.
  backend "s3" {}
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project
      Environment = "artifacts"
      ManagedBy   = "terraform"
    }
  }
}
