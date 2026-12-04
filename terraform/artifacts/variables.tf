variable "project" {
  type    = string
  default = "lab-k8s"
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "ecr_repositories" {
  description = "Container image repositories to create."
  type        = list(string)
  default     = ["demo-app"]
}

variable "pull_account_ids" {
  description = "AWS accounts allowed to pull images (the QA and prod accounts)."
  type        = list(string)
}

variable "release_tag_prefix" {
  description = "Tags starting with this are releases: kept much longer than per-commit builds."
  type        = string
  default     = "v"
}
