locals {
  account_id  = var.context.boundary.cloud_id
  deploy_role = "arn:aws:iam::${local.account_id}:role/factory-deploy"

  # What AWS lists for the role of a cluster in Auto Mode. With them EKS makes and removes nodes,
  # volumes and load balancers as this role.
  cluster_policies = [
    "arn:aws:iam::aws:policy/AmazonEKSBlockStoragePolicyV2",
    "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy",
    "arn:aws:iam::aws:policy/AmazonEKSComputePolicy",
    "arn:aws:iam::aws:policy/AmazonEKSLoadBalancingPolicy",
    "arn:aws:iam::aws:policy/AmazonEKSNetworkingPolicy",
  ]
  node_policies = [
    "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryPullOnly",
    "arn:aws:iam::aws:policy/AmazonEKSWorkerNodeMinimalPolicy",
  ]

  # No action on versions: what the workload deletes or overwrites stays recoverable.
  workload_statements = [
    {
      Effect   = "Allow"
      Action   = ["s3:GetBucketLocation", "s3:ListBucket", "s3:ListBucketMultipartUploads"]
      Resource = [module.backend.arn]
    },
    {
      Effect = "Allow"
      Action = [
        "s3:AbortMultipartUpload",
        "s3:DeleteObject",
        "s3:GetObject",
        "s3:ListMultipartUploadParts",
        "s3:PutObject",
      ]
      Resource = ["${module.backend.arn}/*"]
    },
  ]

  zones = distinct([for subnet in data.aws_subnet.this : subnet.availability_zone])
}

data "aws_subnet" "this" {
  for_each = toset(var.context.network.subnets)

  id = each.value
}

module "cluster_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 100
}

module "cluster_role" {
  source = "../../modules/workload-role"

  context             = var.context
  name                = "${var.name}-cluster"
  services            = ["eks.amazonaws.com"]
  managed_policy_arns = local.cluster_policies
}

module "node_role" {
  source = "../../modules/workload-role"

  context             = var.context
  name                = "${var.name}-nodes"
  services            = ["ec2.amazonaws.com"]
  managed_policy_arns = local.node_policies
}

module "workload_role" {
  source = "../../modules/workload-role"

  context    = var.context
  name       = "${var.name}-workload"
  services   = ["pods.eks.amazonaws.com"]
  statements = local.workload_statements
}

module "backend" {
  source = "../../modules/object-store"

  context = var.context
  name    = "${var.name}-backend"
}

# EKS would make this group itself, and keep the logs for ever.
resource "aws_cloudwatch_log_group" "this" {
  name              = "/aws/eks/${module.cluster_name.value}/cluster"
  retention_in_days = 90
}

# Who else may reach the cluster's API. EKS adds a group of its own, which lets the nodes in; this
# one is on the API alone, not on the nodes. It is in the company's shared network, but owned by this
# account: a group of the network's owner cannot be used here.
resource "aws_security_group" "api" {
  name        = "cluster-api-${module.cluster_name.value}"
  description = "Who may reach the API of the cluster ${module.cluster_name.value}."
  vpc_id      = var.context.network.id
}

resource "aws_vpc_security_group_ingress_rule" "api" {
  # 10.8.0.7/24 as 10.8.0.0/24, which is how AWS keeps it.
  for_each = toset([for cidr in var.api_clients : cidrsubnet(cidr, 0, 0)])

  security_group_id = aws_security_group.api.id
  description       = "Kubernetes API"
  cidr_ipv4         = each.value
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_eks_cluster" "this" {
  name     = module.cluster_name.value
  role_arn = module.cluster_role.role_arn
  version  = var.kubernetes_version

  # AWS refuses a deletion, whoever asks. The README says how to remove a cluster.
  deletion_protection = true

  # When standard support of a version ends, AWS upgrades the cluster. The other choice, which is
  # AWS's default, keeps the version at a higher price.
  upgrade_policy {
    support_type = "STANDARD"
  }

  # No public address, whatever the guardrail public_ip says.
  vpc_config {
    subnet_ids              = var.context.network.subnets
    security_group_ids      = [aws_security_group.api.id]
    endpoint_private_access = true
    endpoint_public_access  = false
  }

  # The identity that makes the cluster would be its administrator without any resource to show for
  # it, and that choice cannot be changed later. The access entry below says it instead.
  access_config {
    authentication_mode                         = "API"
    bootstrap_cluster_creator_admin_permissions = false
  }

  # Auto Mode: EKS takes these four only together.
  bootstrap_self_managed_addons = false

  compute_config {
    enabled       = true
    node_pools    = ["general-purpose", "system"]
    node_role_arn = module.node_role.role_arn
  }

  storage_config {
    block_storage {
      enabled = true
    }
  }

  kubernetes_network_config {
    elastic_load_balancing {
      enabled = true
    }
  }

  enabled_cluster_log_types = ["api", "audit", "authenticator", "controllerManager", "scheduler"]

  lifecycle {
    # Stops a change that would replace the cluster in the plan, before anything is touched.
    prevent_destroy = true

    precondition {
      condition     = length(local.zones) >= 2
      error_message = "The cluster ${var.name} needs subnets in two zones, and the network has them in ${length(local.zones)}. Ask the network team to share a subnet in another zone."
    }
  }

  # The rights come first and go last: with them EKS cleans up. The bucket is here so that a removal
  # which stops at the deletion protection leaves it alone.
  depends_on = [
    module.cluster_role,
    module.node_role,
    module.backend,
    aws_cloudwatch_log_group.this,
  ]
}

# The pipeline's role administers the cluster.
resource "aws_eks_access_entry" "deploy" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = local.deploy_role
}

resource "aws_eks_access_policy_association" "deploy" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = local.deploy_role
  policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster"
  }

  depends_on = [aws_eks_access_entry.deploy]
}

# Who may deploy. Edit is the smallest of AWS's policies that lets a role deploy, and it counts in the
# workload's namespace only. EKS does not let it change who has access there, as Admin would.
#
# count, not for_each: the ARN of a role made in the same run, such as a VM's, is not known in the plan.
resource "aws_eks_access_entry" "deployer" {
  count = length(var.deployers)

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = var.deployers[count.index]
  type          = "STANDARD"

  lifecycle {
    precondition {
      condition     = startswith(var.deployers[count.index], "arn:aws:iam::${local.account_id}:role/")
      error_message = "${var.deployers[count.index]} is not in this account, ${local.account_id}. Name a role of this account in deployers."
    }
  }
}

resource "aws_eks_access_policy_association" "deployer" {
  count = length(var.deployers)

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = aws_eks_access_entry.deployer[count.index].principal_arn
  policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSEditPolicy"

  access_scope {
    type       = "namespace"
    namespaces = [var.namespace]
  }
}

# Pods under this one service account, in this one namespace, get the role. Neither has to exist yet.
resource "aws_eks_pod_identity_association" "workload" {
  cluster_name    = aws_eks_cluster.this.name
  namespace       = var.namespace
  service_account = var.service_account
  role_arn        = module.workload_role.role_arn
}
