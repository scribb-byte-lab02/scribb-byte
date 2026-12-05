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
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.3"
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

# Installs Helm charts (Argo CD) into the cluster this root creates. It logs in as
# whoever runs Terraform (the CI role, or you), so that identity needs an EKS access
# entry: see access.tf and cluster_admin_role_names in envs/<env>.tfvars.
provider "helm" {
  kubernetes = {
    host                   = aws_eks_cluster.this.endpoint
    cluster_ca_certificate = base64decode(aws_eks_cluster.this.certificate_authority[0].data)
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", aws_eks_cluster.this.name, "--region", var.region]
    }
  }
}
