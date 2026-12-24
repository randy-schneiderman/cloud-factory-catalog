mock_provider "aws" {
  source = "../../mocks"
}

# Runs share a state, and an override only counts when a resource is made. So a run with overrides
# of its own has a state_key.
variables {
  context = {
    boundary = {
      cloud    = "aws"
      id       = "acme-orders-dev"
      cloud_id = "222233334444"
      app      = "orders"
      env      = "dev"
      region   = "us-east-1"
    }
    naming     = { pattern = "acme-orders-dev-{resource}" }
    tags       = {}
    network    = { id = "vpc-0a1b2c3d4e5f60718", subnets = ["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"] }
    guardrails = { public_ip = { value = "allowed", enforced_by = "pipeline" } }
  }
}

# Also with public addresses allowed, as here.
run "private" {
  command = plan

  assert {
    condition     = aws_eks_cluster.this.vpc_config[0].endpoint_public_access == false && aws_eks_cluster.this.vpc_config[0].endpoint_private_access == true
    error_message = "the API answers inside the network only"
  }

  assert {
    condition     = aws_eks_cluster.this.vpc_config[0].subnet_ids == toset(["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"])
    error_message = "the cluster is in the company's subnets"
  }

  assert {
    condition     = aws_security_group.api.vpc_id == "vpc-0a1b2c3d4e5f60718" && length(aws_vpc_security_group_ingress_rule.api) == 0
    error_message = "nobody outside the cluster reaches its API by default"
  }
}

# EKS takes the three only together, and only without its own add-ons.
run "auto_mode" {
  command = plan

  assert {
    condition     = aws_eks_cluster.this.compute_config[0].enabled == true
    error_message = "Auto Mode runs the nodes"
  }

  assert {
    condition     = aws_eks_cluster.this.storage_config[0].block_storage[0].enabled == true
    error_message = "Auto Mode makes the volumes"
  }

  assert {
    condition     = aws_eks_cluster.this.kubernetes_network_config[0].elastic_load_balancing[0].enabled == true
    error_message = "Auto Mode makes the load balancers"
  }

  assert {
    condition     = aws_eks_cluster.this.bootstrap_self_managed_addons == false
    error_message = "Auto Mode brings its own add-ons"
  }

  assert {
    condition     = aws_eks_cluster.this.compute_config[0].node_pools == toset(["general-purpose", "system"])
    error_message = "without the built-in node pools no pod would run"
  }
}

run "roles" {
  state_key = "roles"

  override_module {
    target  = module.cluster_role
    outputs = { role_arn = "arn:aws:iam::222233334444:role/for-cluster", role_name = "for-cluster" }
  }

  override_module {
    target  = module.node_role
    outputs = { role_arn = "arn:aws:iam::222233334444:role/for-nodes", role_name = "for-nodes" }
  }

  override_module {
    target  = module.workload_role
    outputs = { role_arn = "arn:aws:iam::222233334444:role/for-workload", role_name = "for-workload" }
  }

  assert {
    condition     = aws_eks_cluster.this.role_arn == "arn:aws:iam::222233334444:role/for-cluster" && aws_eks_cluster.this.compute_config[0].node_role_arn == "arn:aws:iam::222233334444:role/for-nodes"
    error_message = "the cluster and its nodes have a role each"
  }

  assert {
    condition     = aws_eks_pod_identity_association.workload.role_arn == "arn:aws:iam::222233334444:role/for-workload" && output.workload_identity == "arn:aws:iam::222233334444:role/for-workload"
    error_message = "the workload gets its own role, not the cluster's or the nodes'"
  }

  assert {
    condition = toset(local.cluster_policies) == toset([
      "arn:aws:iam::aws:policy/AmazonEKSBlockStoragePolicyV2",
      "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy",
      "arn:aws:iam::aws:policy/AmazonEKSComputePolicy",
      "arn:aws:iam::aws:policy/AmazonEKSLoadBalancingPolicy",
      "arn:aws:iam::aws:policy/AmazonEKSNetworkingPolicy",
    ])
    error_message = "the cluster has what Auto Mode needs and nothing else"
  }

  assert {
    condition = toset(local.node_policies) == toset([
      "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryPullOnly",
      "arn:aws:iam::aws:policy/AmazonEKSWorkerNodeMinimalPolicy",
    ])
    error_message = "a node only joins the cluster and pulls images"
  }
}

run "workload" {
  state_key = "workload"

  variables {
    name            = "billing"
    namespace       = "shop"
    service_account = "web"
  }

  assert {
    condition = (
      aws_eks_pod_identity_association.workload.cluster_name == "acme-orders-dev-billing"
      && aws_eks_pod_identity_association.workload.namespace == "shop"
      && aws_eks_pod_identity_association.workload.service_account == "web"
    )
    error_message = "only the one service account in the one namespace gets the role"
  }

  assert {
    condition     = output.backend_storage == "acme-orders-dev-billing-backend-222233334444" && output.cluster_name == "acme-orders-dev-billing"
    error_message = "the outputs name the bucket and the cluster"
  }

  assert {
    condition     = output.cluster_endpoint == "https://0A1B2C3D4E5F60718293A4B5C6D7E8F9.gr7.us-east-1.eks.amazonaws.com"
    error_message = "the output is the cluster's own address"
  }

  assert {
    condition = local.workload_statements == [
      {
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation", "s3:ListBucket", "s3:ListBucketMultipartUploads"]
        Resource = ["arn:aws:s3:::acme-orders-dev-billing-backend-222233334444"]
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
        Resource = ["arn:aws:s3:::acme-orders-dev-billing-backend-222233334444/*"]
      },
    ]
    error_message = "the workload reads and writes objects in the backend bucket and reaches nothing else"
  }
}

run "access" {
  command = plan

  assert {
    condition     = aws_eks_cluster.this.access_config[0].authentication_mode == "API"
    error_message = "access is given by access entries only, never by a config map in the cluster"
  }

  assert {
    condition     = aws_eks_cluster.this.access_config[0].bootstrap_cluster_creator_admin_permissions == false
    error_message = "whoever makes the cluster gets no access that Terraform does not show"
  }

  assert {
    condition     = length(aws_eks_access_entry.deployer) == 0 && length(aws_eks_access_policy_association.deployer) == 0
    error_message = "nobody has access until deployers names a role: the pipeline has none either"
  }
}

run "protected" {
  command = plan

  assert {
    condition     = aws_eks_cluster.this.deletion_protection == true
    error_message = "AWS refuses to delete the cluster"
  }

  assert {
    condition     = aws_eks_cluster.this.upgrade_policy[0].support_type == "STANDARD"
    error_message = "no version ends in extended support, which costs extra"
  }

  assert {
    condition     = aws_eks_cluster.this.enabled_cluster_log_types == toset(["api", "audit", "authenticator", "controllerManager", "scheduler"])
    error_message = "every log of the control plane is on"
  }

  assert {
    condition     = aws_cloudwatch_log_group.this.name == "/aws/eks/acme-orders-dev-cluster/cluster" && aws_cloudwatch_log_group.this.retention_in_days == 90
    error_message = "the logs go where EKS writes them, and expire"
  }
}

# Every setting away from its default, and each role with an ARN of its own. tests/wiring.yaml looks
# into the modules in this run.
run "wiring" {
  state_key = "wiring"

  variables {
    name               = "billing"
    namespace          = "shop"
    service_account    = "web"
    kubernetes_version = "1.36"
    api_clients        = ["10.8.0.0/24", "192.168.7.9/16"]
    deployers          = ["arn:aws:iam::222233334444:role/acme-orders-dev-vm", "arn:aws:iam::222233334444:role/runners/build"]
  }

  override_resource {
    target = module.cluster_role.aws_iam_role.this
    values = { arn = "arn:aws:iam::222233334444:role/for-cluster" }
  }

  override_resource {
    target = module.node_role.aws_iam_role.this
    values = { arn = "arn:aws:iam::222233334444:role/for-nodes" }
  }

  override_resource {
    target = module.workload_role.aws_iam_role.this
    values = { arn = "arn:aws:iam::222233334444:role/for-workload" }
  }

  override_resource {
    target = aws_security_group.api
    values = { id = "sg-0a910000000000001" }
  }

  assert {
    condition     = aws_eks_cluster.this.version == "1.36"
    error_message = "the cluster runs the version asked for"
  }

  assert {
    condition     = aws_eks_cluster.this.vpc_config[0].security_group_ids == toset(["sg-0a910000000000001"])
    error_message = "the rules for api_clients count for the cluster's API"
  }

  assert {
    condition = (
      toset([for rule in aws_vpc_security_group_ingress_rule.api : rule.cidr_ipv4]) == toset(["10.8.0.0/24", "192.168.0.0/16"])
      && alltrue([for rule in aws_vpc_security_group_ingress_rule.api :
      rule.security_group_id == "sg-0a910000000000001" && rule.ip_protocol == "tcp" && rule.from_port == 443 && rule.to_port == 443])
    )
    error_message = "the ranges in api_clients, and no others, reach the API, on port 443 alone"
  }
}

# Applied: what the module leaves unset is unknown in a plan.
run "in_no_group" {
  state_key = "in_no_group"

  variables {
    deployers = ["arn:aws:iam::222233334444:role/acme-orders-dev-vm"]
  }

  assert {
    condition     = [for entry in aws_eks_access_entry.deployer : length(entry.kubernetes_groups)] == [0]
    error_message = "a deployer is in no Kubernetes group, whose rights would count beside its policy"
  }

  assert {
    condition     = length(aws_security_group.api.ingress) == 0
    error_message = "only the rules for api_clients open the API, none written into the group"
  }
}

# A VM made in the same run: its role's ARN is not known until apply.
run "wired_deployer" {
  command = plan

  module {
    source = "./tests/wired"
  }

  assert {
    condition     = output.cluster_name == "acme-orders-dev-cluster"
    error_message = "a role that does not exist yet can be named in deployers"
  }
}

run "second_account" {
  command = plan

  variables {
    context = {
      boundary   = { cloud = "aws", id = "acme-billing-prod", cloud_id = "333344445555", app = "billing", env = "prod", region = "eu-west-1" }
      naming     = { pattern = "acme-billing-prod-{resource}" }
      tags       = {}
      network    = { id = "vpc-0a1b2c3d4e5f60718", subnets = ["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"] }
      guardrails = {}
    }
    deployers = ["arn:aws:iam::333344445555:role/acme-billing-prod-vm"]
  }

  assert {
    condition = (
      output.backend_storage == "acme-billing-prod-cluster-backend-333344445555"
      && aws_eks_access_entry.deployer[0].principal_arn == "arn:aws:iam::333344445555:role/acme-billing-prod-vm"
    )
    error_message = "the account is the boundary's own"
  }
}

run "long_names" {
  state_key = "long_names"

  variables {
    context = {
      boundary   = { cloud = "aws", id = "acme-orders-dev", cloud_id = "222233334444", app = "orders", env = "dev", region = "us-east-1" }
      naming     = { pattern = "acme-platform-engineering-orders-and-fulfilment-development-environment-shared-{resource}-workloads-emea" }
      tags       = {}
      network    = { id = "vpc-0a1b2c3d4e5f60718", subnets = ["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"] }
      guardrails = {}
    }
  }

  assert {
    condition     = length(output.cluster_name) == 100 && startswith(output.cluster_name, "acme-platform-engineering-")
    error_message = "a long name is cut to the 100 characters EKS takes"
  }

  assert {
    condition     = aws_cloudwatch_log_group.this.name == "/aws/eks/${output.cluster_name}/cluster" && aws_eks_pod_identity_association.workload.cluster_name == output.cluster_name
    error_message = "the log group and the identity go by the name as cut"
  }
}

# Edit, in the workload's namespace alone, on the cluster itself.
run "deployers" {
  command = plan

  variables {
    namespace = "shop"
    deployers = ["arn:aws:iam::222233334444:role/acme-orders-dev-vm", "arn:aws:iam::222233334444:role/runners/build"]
  }

  assert {
    condition = (
      tolist([for entry in aws_eks_access_entry.deployer : entry.principal_arn]) == var.deployers
      && tolist([for policy in aws_eks_access_policy_association.deployer : policy.principal_arn]) == var.deployers
    )
    error_message = "every role in deployers, and no other, gets access"
  }

  assert {
    condition = alltrue([for policy in aws_eks_access_policy_association.deployer :
      policy.policy_arn == "arn:aws:eks::aws:cluster-access-policy/AmazonEKSEditPolicy"
      && policy.access_scope[0].type == "namespace"
      && policy.access_scope[0].namespaces == toset(["shop"])
    ])
    error_message = "a deployer edits what is in the workload's namespace, and nothing else"
  }

  assert {
    condition     = alltrue([for entry in aws_eks_access_entry.deployer : entry.type == "STANDARD"])
    error_message = "a deployer is no node, and is in no group"
  }
}

run "deployer_of_another_account" {
  command = plan

  variables {
    deployers = ["arn:aws:iam::111122223333:role/acme-orders-dev-vm"]
  }

  expect_failures = [aws_eks_access_entry.deployer]
}

run "deployer_is_the_factory" {
  command = plan

  variables {
    deployers = ["arn:aws:iam::222233334444:role/FactoryAdmin"]
  }

  expect_failures = [var.deployers]
}

run "deployer_is_a_person" {
  command = plan

  variables {
    deployers = ["arn:aws:iam::222233334444:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_admin_0a1b2c3d4e5f6071"]
  }

  expect_failures = [var.deployers]
}

run "deployer_is_stack_sets" {
  command = plan

  variables {
    deployers = ["arn:aws:iam::222233334444:role/AWSCloudFormationStackSetExecutionRole"]
  }

  expect_failures = [var.deployers]
}

run "deployer_is_control_tower" {
  command = plan

  variables {
    deployers = ["arn:aws:iam::222233334444:role/AWSControlTowerExecution"]
  }

  expect_failures = [var.deployers]
}

run "deployer_is_aft_execution" {
  command = plan

  variables {
    deployers = ["arn:aws:iam::222233334444:role/AWSAFTExecution"]
  }

  expect_failures = [var.deployers]
}

run "deployer_is_aft_service" {
  command = plan

  variables {
    deployers = ["arn:aws:iam::222233334444:role/AWSAFTService"]
  }

  expect_failures = [var.deployers]
}

run "deployer_is_organization_access" {
  command = plan

  variables {
    deployers = ["arn:aws:iam::222233334444:role/OrganizationAccountAccessRole"]
  }

  expect_failures = [var.deployers]
}

run "deployer_is_own_stack_sets" {
  command = plan

  variables {
    deployers = ["arn:aws:iam::222233334444:role/stacksets-exec-0a1b2c3d"]
  }

  expect_failures = [var.deployers]
}

run "one_subnet" {
  command = plan

  variables {
    context = {
      boundary   = { cloud = "aws", id = "acme-orders-dev", cloud_id = "222233334444", app = "orders", env = "dev", region = "us-east-1" }
      naming     = { pattern = "acme-orders-dev-{resource}" }
      tags       = {}
      network    = { id = "vpc-0a1b2c3d4e5f60718", subnets = ["subnet-0a1b2c3d4e5f60718"] }
      guardrails = {}
    }
  }

  expect_failures = [aws_eks_cluster.this]
}

run "two_subnets_in_one_zone" {
  command = plan

  override_data {
    target = data.aws_subnet.this["subnet-0a1b2c3d4e5f60718"]
    values = { availability_zone = "us-east-1a" }
  }

  override_data {
    target = data.aws_subnet.this["subnet-0b1c2d3e4f5061728"]
    values = { availability_zone = "us-east-1a" }
  }

  expect_failures = [aws_eks_cluster.this]
}

run "public_api_client" {
  command = plan

  variables {
    api_clients = ["0.0.0.0/0"]
  }

  expect_failures = [var.api_clients]
}

run "patch_version" {
  command = plan

  variables {
    kubernetes_version = "1.36.2"
  }

  expect_failures = [var.kubernetes_version]
}

run "wired_namespace" {
  command = plan

  variables {
    namespace = "Shop"
  }

  expect_failures = [var.namespace]
}

run "namespace_of_kubernetes" {
  command = plan

  variables {
    namespace = "kube-system"
    deployers = ["arn:aws:iam::222233334444:role/acme-orders-dev-vm"]
  }

  expect_failures = [var.namespace]
}

run "wired_service_account" {
  command = plan

  variables {
    service_account = "-web"
  }

  expect_failures = [var.service_account]
}
