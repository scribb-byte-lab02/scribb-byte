# One Terraform root for both environments. QA and prod differ only in the
# credentials (which account), the state bucket, and the tfvars file:
#
#   terraform init -backend-config="bucket=<your state bucket in that account>"
#   terraform plan -var-file=qa.tfvars        (or prod.tfvars)

terraform {
  required_version = ">= 1.17"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Partial backend config: the bucket differs per account, so it's supplied at
  # init time. The bucket is created by terraform/bootstrap/<env>.
  backend "s3" {
    bucket = "lab-k8s-tfstate-432714440623"
    key          = "platform/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true # S3-native locking (Terraform >= 1.10), no DynamoDB table needed
  }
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
