# Backend config for the artifacts account. Usage (from terraform/artifacts):
#   terraform init -reconfigure -backend-config=envs/artifacts.backend.hcl

bucket       = "lab-k8s-tfstate-706696170087" # created by terraform/bootstrap/artifacts
key          = "artifacts/terraform.tfstate"
region       = "us-east-1"
use_lockfile = true
