module "name" {
  source = "../names"

  pattern = var.context.naming.pattern
  name    = var.name
  # AWS allows more for a service. How long Express Mode lets it be is not documented where we looked.
  max_length = 60
}

locals {
  name = module.name.value

  sizes = {
    small  = { cpu = "512", memory = "1024" }
    medium = { cpu = "1024", memory = "2048" }
    large  = { cpu = "2048", memory = "4096" }
  }
}

data "aws_subnet" "this" {
  for_each = toset(var.context.network.subnets)

  id = each.value
}

# Pulls the image and writes the logs.
module "execution_role" {
  source = "../workload-role"

  context             = var.context
  name                = "${var.name}-exec"
  services            = ["ecs-tasks.amazonaws.com"]
  managed_policy_arns = ["arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"]
}

# Express Mode makes the load balancer, its certificate and its security groups as this role.
module "infrastructure_role" {
  source = "../workload-role"

  context             = var.context
  name                = "${var.name}-infra"
  services            = ["ecs.amazonaws.com"]
  managed_policy_arns = ["arn:aws:iam::aws:policy/service-role/AmazonECSInfrastructureRoleforExpressGatewayServices"]
}

# What the app itself may do.
module "task_role" {
  source = "../workload-role"

  context    = var.context
  name       = var.name
  services   = ["ecs-tasks.amazonaws.com"]
  statements = var.statements
}

resource "aws_ecs_cluster" "this" {
  name = local.name
}

resource "aws_cloudwatch_log_group" "this" {
  name              = "/ecs/${local.name}"
  retention_in_days = 30
}

# In the company's shared network, but owned by this account: a group of the network's owner cannot
# be used here. Express Mode adds the way in from its load balancer. That rule is not in Terraform,
# so rules are never listed inside this resource, which would remove it.
resource "aws_security_group" "this" {
  # The prefix keeps it apart from a database's group of the same use.
  name        = "service-${local.name}"
  description = "The containers of ${local.name}."
  vpc_id      = var.context.network.id
}

# Where this leads is up to the routes of the company's network.
resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.this.id
  description       = "Everything ${local.name} calls, image registry included"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_ecs_express_gateway_service" "this" {
  service_name            = local.name
  cluster                 = local.name
  cpu                     = local.sizes[var.size].cpu
  memory                  = local.sizes[var.size].memory
  cpu_architecture        = "X86_64"
  health_check_path       = var.health_path
  execution_role_arn      = module.execution_role.role_arn
  infrastructure_role_arn = module.infrastructure_role.role_arn
  task_role_arn           = module.task_role.role_arn
  # An app that does not become healthy fails the run.
  wait_for_steady_state = true

  primary_container {
    image          = var.image
    container_port = var.port

    aws_logs_configuration = [{
      log_group         = aws_cloudwatch_log_group.this.name
      log_stream_prefix = "app"
    }]

    dynamic "environment" {
      for_each = var.variables

      content {
        name  = environment.key
        value = environment.value
      }
    }
  }

  network_configuration = [{
    subnets         = toset(var.context.network.subnets)
    security_groups = toset(concat([aws_security_group.this.id], var.security_group_ids))
  }]

  depends_on = [aws_ecs_cluster.this, aws_vpc_security_group_egress_rule.all]

  lifecycle {
    precondition {
      condition     = length(distinct([for subnet in data.aws_subnet.this : subnet.availability_zone])) >= 2
      error_message = "The service ${var.name} needs subnets in two zones, and the network has them in ${length(distinct([for subnet in data.aws_subnet.this : subnet.availability_zone]))}. Ask the network team to share a subnet in another zone."
    }

    # Express Mode has no setting for it: it makes the load balancer internal when no subnet leads to
    # an internet gateway.
    precondition {
      condition     = !anytrue([for subnet in data.aws_subnet.this : subnet.map_public_ip_on_launch])
      error_message = "The service ${var.name} needs private subnets, and the network has one that hands out public addresses. The load balancer would be open to the internet."
    }

    postcondition {
      condition     = length(self.ingress_paths) > 0 && alltrue([for path in self.ingress_paths : path.access_type == "PRIVATE"])
      error_message = "The load balancer of ${var.name} is not internal. A subnet of the network must lead to an internet gateway: name a network of private subnets, and remove this service."
    }
  }
}
