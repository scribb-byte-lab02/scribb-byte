# QA: same shape as prod, smaller and cheaper. The differences below are the
# typical ones companies accept between QA and prod.

environment = "qa"
tfstate_bucket = "lab-k8s-tfstate-432714440623"

vpc_cidr    = "10.10.0.0/16"

az_count           = 2    # minimum EKS allows
single_nat_gateway = true # one NAT (~$33/mo) instead of one per AZ

node_instance_types = ["t3.medium"]
node_min_size       = 2
node_desired_size   = 2
node_max_size       = 4

cluster_log_types = [] # no control-plane logs in QA
