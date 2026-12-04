# EKS = AWS runs the Kubernetes control plane (API server, etcd, scheduler) in
# an AWS-owned account; you run the worker nodes in YOUR VPC. The control plane
# reaches your nodes through ENIs it places in the subnets you give it.

locals {
  cluster_name = local.name
}

# --- Control plane ---------------------------------------------------------

data "aws_iam_policy_document" "cluster_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "cluster" {
  name               = "${local.cluster_name}-cluster"
  assume_role_policy = data.aws_iam_policy_document.cluster_assume.json
}

resource "aws_iam_role_policy_attachment" "cluster" {
  role       = aws_iam_role.cluster.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

# Created explicitly so it gets a retention period (EKS would otherwise create
# it with "never expire").
resource "aws_cloudwatch_log_group" "cluster" {
  name              = "/aws/eks/${local.cluster_name}/cluster"
  retention_in_days = var.cluster_log_retention_days
}

resource "aws_eks_cluster" "this" {
  name     = local.cluster_name
  version  = var.kubernetes_version
  role_arn = aws_iam_role.cluster.arn

  vpc_config {
    subnet_ids              = aws_subnet.private[*].id
    endpoint_private_access = true # nodes talk to the API inside the VPC
    endpoint_public_access  = true # you + GitHub runners talk to it over the internet
    public_access_cidrs     = var.cluster_endpoint_public_access_cidrs
  }

  access_config {
    # "API" = who-can-use-kubectl is managed with EKS access entries (below),
    # not the old aws-auth ConfigMap.
    authentication_mode = "API"
    # Don't silently make whoever ran `apply` an admin; grant access explicitly.
    bootstrap_cluster_creator_admin_permissions = false
  }

  # We install the core add-ons ourselves as EKS managed add-ons (below), so
  # their versions are visible and upgradeable through Terraform.
  bootstrap_self_managed_addons = false

  enabled_cluster_log_types = var.cluster_log_types

  # Versions past standard support switch to "extended support" at 6x the
  # hourly price. STANDARD makes EKS auto-upgrade instead of charging more.
  upgrade_policy {
    support_type = "STANDARD"
  }

  depends_on = [
    aws_iam_role_policy_attachment.cluster,
    aws_cloudwatch_log_group.cluster,
  ]
}

# --- Worker nodes (managed node group) -------------------------------------

data "aws_iam_policy_document" "node_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "node" {
  name               = "${local.cluster_name}-node"
  assume_role_policy = data.aws_iam_policy_document.node_assume.json
}

resource "aws_iam_role_policy_attachment" "node" {
  for_each = toset([
    "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy",          # join the cluster
    "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy",               # VPC CNI assigns pod IPs (ENIs)
    "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly", # pull images from ECR (incl. the artifacts account)
  ])
  role       = aws_iam_role.node.name
  policy_arn = each.value
}

resource "aws_eks_node_group" "default" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "default"
  node_role_arn   = aws_iam_role.node.arn
  subnet_ids      = aws_subnet.private[*].id

  ami_type       = "AL2023_x86_64_STANDARD"
  capacity_type  = "ON_DEMAND"
  instance_types = var.node_instance_types

  scaling_config {
    min_size     = var.node_min_size
    desired_size = var.node_desired_size
    max_size     = var.node_max_size
  }

  update_config {
    max_unavailable = 1 # rolling replacement during AMI / version upgrades
  }

  lifecycle {
    # Once an autoscaler runs, it owns desired_size; don't fight it.
    ignore_changes = [scaling_config[0].desired_size]
  }

  depends_on = [
    aws_iam_role_policy_attachment.node,
    aws_eks_addon.before_nodes, # nodes can't become Ready without the CNI
  ]
}

# --- Add-ons ---------------------------------------------------------------
# vpc-cni                - gives each pod an IP from your VPC
# kube-proxy             - Service networking on each node
# eks-pod-identity-agent - lets pods assume IAM roles (used by the LB controller later)
# coredns                - in-cluster DNS; it's a Deployment, so it needs nodes first

locals {
  addons_before_nodes = ["vpc-cni", "kube-proxy", "eks-pod-identity-agent"]
}

data "aws_eks_addon_version" "this" {
  for_each = toset(concat(local.addons_before_nodes, ["coredns"]))

  addon_name         = each.key
  kubernetes_version = aws_eks_cluster.this.version
  most_recent        = false # AWS's default version for this k8s version, not bleeding edge
}

resource "aws_eks_addon" "before_nodes" {
  for_each = toset(local.addons_before_nodes)

  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = each.key
  addon_version               = data.aws_eks_addon_version.this[each.key].version
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"
}

resource "aws_eks_addon" "coredns" {
  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = "coredns"
  addon_version               = data.aws_eks_addon_version.this["coredns"].version
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [aws_eks_node_group.default]
}
