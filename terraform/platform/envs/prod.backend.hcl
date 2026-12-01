# Backend config for prod. Usage (from terraform/platform):
#   terraform init -reconfigure -backend-config=envs/prod.backend.hcl

bucket       = "lab-k8s-tfstate-267908812252" # created by terraform/bootstrap/prod
key          = "platform/terraform.tfstate"
region       = "us-east-1"
use_lockfile = true # S3-native locking (Terraform >= 1.10), no DynamoDB table needed
