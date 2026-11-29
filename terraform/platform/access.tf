# Who can talk to the Kubernetes API, and with what rights.
#
# EKS authenticates with IAM (`aws eks get-token`), then maps the IAM principal
# to Kubernetes permissions through "access entries" + "access policies".
#
#   SSO admin role              -> cluster admin (you, with kubectl)
#   var.cluster_admin_role_names  -> cluster admin (e.g. a role your CI deploys with)
#   var.cluster_viewer_role_names -> read-only     (e.g. a role your CI diffs/plans with)

data "aws_iam_roles" "sso_admin" {
  name_regex  = var.sso_admin_role_name_regex
  path_prefix = "/aws-reserved/sso.amazonaws.com/"
}

data "aws_iam_role" "admin" {
  for_each = toset(var.cluster_admin_role_names)
  name     = each.key
}

data "aws_iam_role" "viewer" {
  for_each = toset(var.cluster_viewer_role_names)
  name     = each.key
}

locals {
  cluster_access = merge(
    { for arn in data.aws_iam_roles.sso_admin.arns : arn => "AmazonEKSClusterAdminPolicy" },
    { for r in data.aws_iam_role.admin : r.arn => "AmazonEKSClusterAdminPolicy" },
    { for r in data.aws_iam_role.viewer : r.arn => "AmazonEKSViewPolicy" },
  )
}

resource "aws_eks_access_entry" "this" {
  for_each = local.cluster_access

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.key
}

resource "aws_eks_access_policy_association" "this" {
  for_each = local.cluster_access

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.key
  policy_arn    = "arn:aws:eks::aws:cluster-access-policy/${each.value}"

  access_scope {
    type = "cluster"
  }

  depends_on = [aws_eks_access_entry.this]
}
