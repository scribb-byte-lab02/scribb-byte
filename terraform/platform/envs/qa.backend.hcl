# Backend config for qa. Usage (from terraform/platform):
#   terraform init -reconfigure -backend-config=envs/qa.backend.hcl

bucket       = "lab-k8s-tfstate-432714440623" # created by terraform/bootstrap/qa
key          = "platform/terraform.tfstate"
region       = "us-east-1"
use_lockfile = true # S3-native locking (Terraform >= 1.10), no DynamoDB table needed
