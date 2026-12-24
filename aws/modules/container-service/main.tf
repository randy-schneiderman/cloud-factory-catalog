module "name" {
  source = "../names"

  # ECS takes no dots.
  pattern    = replace(var.context.naming.pattern, ".", "-")
  name       = var.name
  max_length = 60
}

# Load balancers and target groups take 32 letters, digits and hyphens.
module "short_name" {
  source = "../names"

  pattern    = replace(var.context.naming.pattern, "/[._]/", "-")
  name       = var.name
  max_length = 32
}

locals {
  name = module.name.value

  sizes = {
    small  = { cpu = "512", memory = "1024" }
    medium = { cpu = "1024", memory = "2048" }
    large  = { cpu = "2048", memory = "4096" }
  }

  # By the host name, which comes with the certificate: another item may make the certificate, and
  # the number of listeners must be known before that.
  scheme = var.hostname == null ? "HTTP" : "HTTPS"
  # Where the load balancer listens. There is one listener, so with a certificate no plain HTTP.
  listen = local.scheme == "HTTP" ? 80 : 443

  # Further ranges, as network addresses. AWS refuses a second rule for a range that has one.
  clients = setsubtract(
    [for cidr in var.client_cidrs : cidrsubnet(cidr, 0, 0)],
    [for subnet in data.aws_subnet.this : subnet.cidr_block],
  )

  zones = { for id, subnet in data.aws_subnet.this : subnet.availability_zone => id... }
}

data "aws_subnet" "this" {
  for_each = toset(var.context.network.subnets)

  id = each.value
}

# Pulls the image and writes the logs.
module "execution_role" {
  source = "../workload-role"

  context = var.context
  # A use's name holds no underscore, so no other use has this role name.
  name                = "${var.name}_exec"
  services            = ["ecs-tasks.amazonaws.com"]
  managed_policy_arns = ["arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"]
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

# Both groups are in the company's shared network, but owned by this account: a group of the
# network's owner cannot be used here. The prefixes keep them apart from each other and from a
# database's group of the same use.
resource "aws_security_group" "load_balancer" {
  name        = "load-balancer-${local.name}"
  description = "The load balancer of ${local.name}."
  vpc_id      = var.context.network.id
}

resource "aws_security_group" "this" {
  name        = "service-${local.name}"
  description = "The containers of ${local.name}."
  vpc_id      = var.context.network.id
}

# The factory knows the network by its subnets only, so those may always call.
# The rules follow the listener: one that AWS refuses, over its certificate say, then leaves the old
# listener and its open port as they were.
resource "aws_vpc_security_group_ingress_rule" "load_balancer" {
  for_each = data.aws_subnet.this

  security_group_id = aws_security_group.load_balancer.id
  description       = "${local.name} from ${each.key}"
  cidr_ipv4         = each.value.cidr_block
  ip_protocol       = "tcp"
  from_port         = local.listen
  to_port           = local.listen

  depends_on = [aws_lb_listener.this]
}

resource "aws_vpc_security_group_ingress_rule" "client" {
  for_each = local.clients

  security_group_id = aws_security_group.load_balancer.id
  description       = "${local.name} from ${each.key}"
  cidr_ipv4         = each.key
  ip_protocol       = "tcp"
  from_port         = local.listen
  to_port           = local.listen

  depends_on = [aws_lb_listener.this]
}

resource "aws_vpc_security_group_egress_rule" "load_balancer" {
  security_group_id            = aws_security_group.load_balancer.id
  description                  = "To the containers of ${local.name}"
  referenced_security_group_id = aws_security_group.this.id
  ip_protocol                  = "tcp"
  from_port                    = var.port
  to_port                      = var.port
}

resource "aws_vpc_security_group_ingress_rule" "this" {
  security_group_id            = aws_security_group.this.id
  description                  = "From the load balancer of ${local.name}"
  referenced_security_group_id = aws_security_group.load_balancer.id
  ip_protocol                  = "tcp"
  from_port                    = var.port
  to_port                      = var.port
}

# Where this leads is up to the routes of the company's network.
resource "aws_vpc_security_group_egress_rule" "this" {
  security_group_id = aws_security_group.this.id
  description       = "Everything ${local.name} calls, image registry included"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_lb" "this" {
  name               = module.short_name.value
  load_balancer_type = "application"
  # Said though a guardrail refuses anything else.
  internal        = true
  security_groups = [aws_security_group.load_balancer.id]
  # It takes one subnet for each zone.
  subnets                    = [for ids in values(local.zones) : sort(ids)[0]]
  drop_invalid_header_fields = true
  # It holds no data, and protection would block a repair.
  enable_deletion_protection = false

  lifecycle {
    precondition {
      condition     = length(local.zones) >= 2
      error_message = "The service ${var.name} needs subnets in two zones, and the network has them in ${length(local.zones)}. Ask the network team to share a subnet in another zone."
    }
  }
}

resource "aws_lb_target_group" "this" {
  name        = module.short_name.value
  target_type = "ip"
  vpc_id      = var.context.network.id
  protocol    = "HTTP"
  # Not used: ECS registers each container with its own port. Kept fixed, since another number would
  # replace the group while the listener still uses it.
  port                 = 80
  deregistration_delay = 30

  health_check {
    path    = var.health_path
    port    = "traffic-port"
    matcher = "200-299"
  }
}

# One listener for the scheme in use. Changed in place to HTTP, a listener would keep its TLS policy,
# which AWS refuses. So another scheme makes another listener, on a port of its own.
resource "aws_lb_listener" "this" {
  for_each = toset([local.scheme])

  load_balancer_arn = aws_lb.this.arn
  port              = local.listen
  protocol          = each.key
  certificate_arn   = var.certificate_arn
  # TLS 1.2 and 1.3 only.
  ssl_policy = var.certificate_arn == null ? null : "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }

  lifecycle {
    # The new listener, then the rules, then the old listener goes.
    create_before_destroy = true

    precondition {
      condition     = (var.certificate_arn == null) == (var.hostname == null)
      error_message = "certificate_arn and hostname go together, and ${var.hostname == null ? "hostname" : "certificate_arn"} is missing."
    }

    precondition {
      condition     = var.certificate_arn == null || startswith(coalesce(var.certificate_arn, "none"), "arn:aws:acm:${var.context.boundary.region}:${var.context.boundary.cloud_id}:certificate/")
      error_message = "certificate_arn must name a certificate in ${var.context.boundary.region} of account ${var.context.boundary.cloud_id}: a load balancer takes no other."
    }
  }
}

resource "aws_ecs_task_definition" "this" {
  family                   = local.name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = local.sizes[var.size].cpu
  memory                   = local.sizes[var.size].memory
  execution_role_arn       = module.execution_role.role_arn
  task_role_arn            = module.task_role.role_arn
  # Earlier revisions stay, so that a failed deployment has one to go back to.
  skip_destroy = true

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name         = "app"
    image        = var.image
    essential    = true
    portMappings = [{ containerPort = var.port, hostPort = var.port, protocol = "tcp" }]
    environment  = [for name, value in var.variables : { name = name, value = value }]
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.this.name
        "awslogs-region"        = var.context.boundary.region
        "awslogs-stream-prefix" = "app"
      }
    }
  }])
}

resource "aws_ecs_service" "this" {
  name            = local.name
  cluster         = aws_ecs_cluster.this.arn
  task_definition = aws_ecs_task_definition.this.arn
  launch_type     = "FARGATE"
  desired_count   = 1
  # The old container stays until the new one is healthy.
  deployment_minimum_healthy_percent = 100
  # Time for the app to start before a failed health check counts.
  health_check_grace_period_seconds = 120
  # The run waits until the app is healthy.
  wait_for_steady_state = true
  # The containers get the service's tags, cost_center among them.
  propagate_tags = "SERVICE"

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  network_configuration {
    subnets          = var.context.network.subnets
    security_groups  = concat([aws_security_group.this.id], var.security_group_ids)
    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.this.arn
    container_name   = "app"
    container_port   = var.port
  }

  # ECS refuses a target group without a listener, and the first container needs every way open.
  depends_on = [
    aws_lb_listener.this,
    aws_vpc_security_group_egress_rule.load_balancer,
    aws_vpc_security_group_egress_rule.this,
    aws_vpc_security_group_ingress_rule.this,
  ]

  lifecycle {
    # After a rollback the service is steady again, and the run would pass with the old version.
    postcondition {
      condition     = self.task_definition == aws_ecs_task_definition.this.arn
      error_message = "The new version of ${var.name} did not become healthy, and ECS went back to the one before. Its log group is ${aws_cloudwatch_log_group.this.name}."
    }
  }
}
