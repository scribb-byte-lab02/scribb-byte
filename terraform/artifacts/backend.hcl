# Backend config for the artifacts account. Usage (from terraform/artifacts):
#   terraform init -reconfigure -backend-config=backend.hcl

bucket       = "lab-k8s-tfstate-CHANGE-ME" # created by terraform/bootstrap/artifacts (its state_bucket output)
key          = "artifacts/terraform.tfstate"
region       = "us-east-1"
use_lockfile = true
