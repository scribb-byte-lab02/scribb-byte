# Chicken-and-egg: the state bucket is created BY this config, so the first
# apply has to use local state. After the first apply:
#   1. Uncomment the block below.
#   2. terraform init -migrate-state -backend-config="bucket=<state_bucket output>"
#   3. Delete the local terraform.tfstate* files and commit this file.

terraform {
  backend "s3" {
    key          = "bootstrap/terraform.tfstate"
    region       = "us-east-1"
    profile      = "lab-artifacts"
    use_lockfile = true
  }
}
