variable "environment" {
  description = "qa or prod."
  type        = string
  validation {
    condition     = contains(["qa", "prod"], var.environment)
    error_message = "environment must be qa or prod."
  }
}

variable "project" {
  type    = string
  default = "lab-k8s"
}

variable "region" {
  type    = string
  default = "us-east-1"
}

# --- Network ---------------------------------------------------------------

variable "vpc_cidr" {
  description = "VPC CIDR. Use non-overlapping ranges per environment so they could be peered later."
  type        = string
}

variable "az_count" {
  description = "Number of availability zones (EKS needs at least 2)."
  type        = number
  validation {
    condition     = var.az_count >= 2 && var.az_count <= 3
    error_message = "az_count must be 2 or 3."
  }
}

variable "single_nat_gateway" {
  description = "true = one shared NAT gateway (cheaper, one AZ failure takes out egress). false = one per AZ."
  type        = bool
}

# --- EKS -------------------------------------------------------------------

variable "kubernetes_version" {
  type    = string
  default = "1.37"
}

variable "cluster_log_types" {
  description = "Control-plane log types to send to CloudWatch (api, audit, authenticator, controllerManager, scheduler)."
  type        = list(string)
  default     = []
}

variable "cluster_log_retention_days" {
  type    = number
  default = 30
}

variable "cluster_endpoint_public_access_cidrs" {
  description = <<-EOT
    Who can reach the Kubernetes API over the internet. GitHub-hosted runners
    use a huge, changing IP range, so this stays open and access is controlled by
    IAM + EKS access entries. Companies that want it closed run self-hosted
    runners inside the VPC and use a private-only endpoint.
  EOT
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "node_instance_types" {
  type = list(string)
}

variable "node_min_size" {
  type = number
}

variable "node_desired_size" {
  type = number
}

variable "node_max_size" {
  type = number
}

# --- Access ----------------------------------------------------------------

variable "cluster_admin_role_names" {
  description = "Names of IAM roles (in this account) to grant cluster-admin. The roles must already exist."
  type        = list(string)
  default     = []
}

variable "cluster_viewer_role_names" {
  description = "Names of IAM roles (in this account) to grant read-only cluster access. The roles must already exist."
  type        = list(string)
  default     = []
}

variable "sso_admin_role_name_regex" {
  description = "IAM Identity Center admin role(s) that get cluster-admin, so humans can use kubectl."
  type        = string
  default     = "AWSReservedSSO_AdministratorAccess_.*"
}

# --- Argo CD ---------------------------------------------------------------

variable "gitops_repo_url" {
  description = "Git repo Argo CD deploys from. Public, so Argo CD needs no credentials to read it."
  type        = string
  default     = "https://github.com/scribb-byte-lab02/scribb-byte-gitops.git"
}

variable "argocd_chart_version" {
  description = "argo-cd Helm chart version (https://artifacthub.io/packages/helm/argo/argo-cd)."
  type        = string
  default     = "10.20.4" # Argo CD v3.6.4
}

variable "argocd_apps_chart_version" {
  description = "argocd-apps Helm chart version, used to create the root Application."
  type        = string
  default     = "2.0.10"
}

# --- AWS Load Balancer Controller --------------------------------------------

variable "load_balancer_controller_chart_version" {
  description = <<-EOT
    aws-load-balancer-controller Helm chart version (same as the controller version).
    When you change it, also refresh policies/aws-load-balancer-controller.json from that
    release's docs/install/iam_policy.json.
  EOT
  type        = string
  default     = "3.7.1"
}

variable "gateway_api_version" {
  description = "Gateway API CRDs to install. Use the version the controller release is built for (its docs/guide/gateway/gateway.md)."
  type        = string
  default     = "v1.6.0"
}
