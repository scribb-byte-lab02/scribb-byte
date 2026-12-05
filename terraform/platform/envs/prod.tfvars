# Prod: built for availability and auditability.

environment = "prod"

vpc_cidr = "10.20.0.0/16" # doesn't overlap QA, so the VPCs could be peered later

az_count           = 3     # survive the loss of an AZ
single_nat_gateway = false # one NAT per AZ: an AZ outage doesn't cut egress for the others

node_instance_types = ["t3.medium"]
node_min_size       = 3 # at least one node per AZ
node_desired_size   = 3
node_max_size       = 6

# Audit + authenticator logs answer "who did what to the cluster".
cluster_log_types = ["api", "audit", "authenticator"]

# The CI role gets cluster-admin, so the pipeline can install Argo CD (argocd.tf).
cluster_admin_role_names = ["github-tf-apply"]
