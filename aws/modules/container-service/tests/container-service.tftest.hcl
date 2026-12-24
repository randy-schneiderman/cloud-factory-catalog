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
    guardrails = {}
  }
  name        = "api"
  image       = "registry.example.com/orders:1"
  port        = 8080
  health_path = "/health"
  size        = "small"
  variables   = { LOG_LEVEL = "info", DATABASE_AUTH = "secret" }
  statements = [{
    Effect   = "Allow"
    Action   = ["secretsmanager:GetSecretValue"]
    Resource = ["arn:aws:secretsmanager:us-east-1:222233334444:secret:one"]
  }]
}

run "container" {
  assert {
    condition = jsondecode(aws_ecs_task_definition.this.container_definitions) == [{
      name         = "app"
      image        = "registry.example.com/orders:1"
      essential    = true
      portMappings = [{ containerPort = 8080, hostPort = 8080, protocol = "tcp" }]
      environment  = [{ name = "DATABASE_AUTH", value = "secret" }, { name = "LOG_LEVEL", value = "info" }]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = "/ecs/acme-orders-dev-api"
          "awslogs-region"        = "us-east-1"
          "awslogs-stream-prefix" = "app"
        }
      }
    }]
    error_message = "one container, with the app's image, port, variables and log group"
  }

  assert {
    condition = (
      aws_ecs_task_definition.this.requires_compatibilities == toset(["FARGATE"])
      && aws_ecs_task_definition.this.network_mode == "awsvpc"
      && aws_ecs_task_definition.this.runtime_platform[0].cpu_architecture == "X86_64"
      && aws_ecs_task_definition.this.skip_destroy == true
    )
    error_message = "a Fargate task, whose earlier revisions stay for a rollback"
  }

  assert {
    condition     = aws_cloudwatch_log_group.this.name == "/ecs/acme-orders-dev-api" && aws_cloudwatch_log_group.this.retention_in_days == 30
    error_message = "logs go to a group that does not keep them for ever"
  }
}

run "service" {
  state_key = "service"

  override_resource {
    target = aws_security_group.this
    values = { id = "sg-0c11e47000000000a" }
  }

  override_resource {
    target = aws_security_group.load_balancer
    values = { id = "sg-01b00000000000000" }
  }

  assert {
    condition = (
      aws_ecs_service.this.network_configuration[0].assign_public_ip == false
      && aws_ecs_service.this.network_configuration[0].subnets == toset(["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"])
      && aws_ecs_service.this.network_configuration[0].security_groups == toset(["sg-0c11e47000000000a"])
      && output.security_group_id == "sg-0c11e47000000000a"
    )
    error_message = "the containers are in the company's network, in their own group, with no public address"
  }

  assert {
    condition = (
      aws_ecs_service.this.launch_type == "FARGATE"
      && aws_ecs_service.this.desired_count == 1
      && aws_ecs_service.this.deployment_circuit_breaker[0].enable == true
      && aws_ecs_service.this.deployment_circuit_breaker[0].rollback == true
      && aws_ecs_service.this.wait_for_steady_state == true
    )
    error_message = "a failed deployment is rolled back"
  }

  assert {
    condition     = aws_ecs_service.this.deployment_minimum_healthy_percent == 100 && aws_ecs_service.this.health_check_grace_period_seconds == 120
    error_message = "the old container stays until the new one is healthy, which has two minutes to start"
  }

  assert {
    condition     = aws_ecs_service.this.propagate_tags == "SERVICE"
    error_message = "the containers carry the service's tags, cost_center among them"
  }

  assert {
    condition     = [for lb in aws_ecs_service.this.load_balancer : [lb.container_name, lb.container_port, lb.target_group_arn]] == [["app", 8080, aws_lb_target_group.this.arn]]
    error_message = "the containers are behind the load balancer"
  }
}

run "more_security_groups" {
  state_key = "more_security_groups"

  override_resource {
    target = aws_security_group.this
    values = { id = "sg-0c11e47000000000a" }
  }

  override_resource {
    target = aws_security_group.load_balancer
    values = { id = "sg-01b00000000000000" }
  }

  variables {
    security_group_ids = ["sg-0e000000000000000"]
  }

  assert {
    condition     = aws_ecs_service.this.network_configuration[0].security_groups == toset(["sg-0c11e47000000000a", "sg-0e000000000000000"])
    error_message = "further groups come beside its own"
  }
}

run "load_balancer" {
  state_key = "load_balancer"

  override_resource {
    target = aws_security_group.this
    values = { id = "sg-0c11e47000000000a" }
  }

  override_resource {
    target = aws_security_group.load_balancer
    values = { id = "sg-01b00000000000000" }
  }

  assert {
    condition     = aws_lb.this.internal == true && aws_lb.this.load_balancer_type == "application"
    error_message = "the load balancer has no public address"
  }

  assert {
    condition     = aws_lb.this.security_groups == toset(["sg-01b00000000000000"]) && aws_lb.this.subnets == toset(["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"])
    error_message = "it has a group of its own"
  }

  assert {
    condition     = aws_lb.this.drop_invalid_header_fields == true && aws_lb.this.enable_deletion_protection == false
    error_message = "bad headers are dropped, and a repair may replace it"
  }

  assert {
    condition = (
      aws_lb_target_group.this.target_type == "ip"
      && aws_lb_target_group.this.vpc_id == "vpc-0a1b2c3d4e5f60718"
      && aws_lb_target_group.this.health_check[0].path == "/health"
      && aws_lb_target_group.this.health_check[0].port == "traffic-port"
      && aws_lb_target_group.this.health_check[0].matcher == "200-299"
    )
    error_message = "health is asked on the app's own port and path"
  }

  assert {
    condition     = [for action in aws_lb_listener.this["HTTP"].default_action : [action.type, action.target_group_arn]] == [["forward", aws_lb_target_group.this.arn]]
    error_message = "every request goes to the containers"
  }
}

# Who may talk to whom: the network's subnets to the load balancer, it to the containers, no other way.
run "ways_in" {
  state_key = "ways_in"

  override_resource {
    target = aws_security_group.this
    values = { id = "sg-0c11e47000000000a" }
  }

  override_resource {
    target = aws_security_group.load_balancer
    values = { id = "sg-01b00000000000000" }
  }

  override_data {
    target = data.aws_subnet.this["subnet-0a1b2c3d4e5f60718"]
    values = { availability_zone = "us-east-1a", cidr_block = "10.0.1.0/24" }
  }

  override_data {
    target = data.aws_subnet.this["subnet-0b1c2d3e4f5061728"]
    values = { availability_zone = "us-east-1b", cidr_block = "10.0.2.0/24" }
  }

  assert {
    condition = { for id, rule in aws_vpc_security_group_ingress_rule.load_balancer : id => [rule.security_group_id, rule.cidr_ipv4, rule.ip_protocol, rule.from_port, rule.to_port] } == {
      "subnet-0a1b2c3d4e5f60718" = ["sg-01b00000000000000", "10.0.1.0/24", "tcp", 80, 80]
      "subnet-0b1c2d3e4f5061728" = ["sg-01b00000000000000", "10.0.2.0/24", "tcp", 80, 80]
    }
    error_message = "only the subnets of the network reach the load balancer"
  }

  assert {
    condition = (
      aws_vpc_security_group_ingress_rule.this.security_group_id == "sg-0c11e47000000000a"
      && aws_vpc_security_group_ingress_rule.this.referenced_security_group_id == "sg-01b00000000000000"
      && aws_vpc_security_group_ingress_rule.this.cidr_ipv4 == null
      && aws_vpc_security_group_ingress_rule.this.cidr_ipv6 == null
      && aws_vpc_security_group_ingress_rule.this.prefix_list_id == null
      && aws_vpc_security_group_ingress_rule.this.ip_protocol == "tcp"
      && aws_vpc_security_group_ingress_rule.this.from_port == 8080
      && aws_vpc_security_group_ingress_rule.this.to_port == 8080
    )
    error_message = "only the load balancer reaches the containers, on their port"
  }

  assert {
    condition = (
      aws_vpc_security_group_egress_rule.load_balancer.security_group_id == "sg-01b00000000000000"
      && aws_vpc_security_group_egress_rule.load_balancer.referenced_security_group_id == "sg-0c11e47000000000a"
      && aws_vpc_security_group_egress_rule.load_balancer.from_port == 8080
      && aws_vpc_security_group_egress_rule.load_balancer.to_port == 8080
    )
    error_message = "the load balancer reaches nothing but the containers"
  }

  assert {
    condition = (
      aws_vpc_security_group_egress_rule.this.security_group_id == "sg-0c11e47000000000a"
      && aws_vpc_security_group_egress_rule.this.cidr_ipv4 == "0.0.0.0/0"
      && aws_vpc_security_group_egress_rule.this.ip_protocol == "-1"
    )
    error_message = "the containers may call anything, the image registry included"
  }

  # Rules written into a group itself would not show among the rules above.
  assert {
    condition     = length(aws_security_group.this.ingress) == 0 && length(aws_security_group.load_balancer.ingress) == 0
    error_message = "no other way in"
  }
}

run "http_without_a_certificate" {
  state_key = "http"

  override_resource {
    target = aws_lb.this
    values = {
      arn      = "arn:aws:elasticloadbalancing:us-east-1:222233334444:loadbalancer/app/api/0a1b2c3d4e5f6071"
      dns_name = "internal-api.example.elb.amazonaws.com"
    }
  }

  assert {
    condition     = aws_lb_listener.this["HTTP"].port == 80 && aws_lb_listener.this["HTTP"].protocol == "HTTP" && aws_lb_listener.this["HTTP"].certificate_arn == null
    error_message = "plain HTTP on 80"
  }

  assert {
    condition     = output.url == "http://internal-api.example.elb.amazonaws.com"
    error_message = "the address says http"
  }
}

run "https_with_a_certificate" {
  state_key = "https"

  override_resource {
    target = aws_lb.this
    values = {
      arn      = "arn:aws:elasticloadbalancing:us-east-1:222233334444:loadbalancer/app/api/0a1b2c3d4e5f6071"
      dns_name = "internal-api.example.elb.amazonaws.com"
    }
  }

  variables {
    certificate_arn = "arn:aws:acm:us-east-1:222233334444:certificate/0a1b2c3d-0000-0000-0000-000000000000"
    hostname        = "orders.acme.example"
  }

  # One listener is all there is, so no plain HTTP is left.
  assert {
    condition = (
      aws_lb_listener.this["HTTPS"].port == 443
      && aws_lb_listener.this["HTTPS"].protocol == "HTTPS"
      && aws_lb_listener.this["HTTPS"].certificate_arn == "arn:aws:acm:us-east-1:222233334444:certificate/0a1b2c3d-0000-0000-0000-000000000000"
      && aws_lb_listener.this["HTTPS"].ssl_policy == "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
    )
    error_message = "HTTPS on 443 with TLS 1.2 or later"
  }

  assert {
    condition     = alltrue([for rule in aws_vpc_security_group_ingress_rule.load_balancer : rule.from_port == 443 && rule.to_port == 443])
    error_message = "port 80 is closed"
  }

  assert {
    condition     = output.url == "https://orders.acme.example"
    error_message = "the address says https"
  }
}

# The next two runs share a state. An override only counts when a resource is made, so the second
# ARN shows that the listener was made anew: changed in place, it would keep its TLS policy, which
# AWS refuses with HTTP.
run "certificate_there" {
  state_key = "certificate_away"

  override_resource {
    target = aws_lb_listener.this["HTTPS"]
    values = { arn = "arn:aws:elasticloadbalancing:us-east-1:222233334444:listener/app/api/0a1b2c3d4e5f6071/https" }
  }

  variables {
    certificate_arn = "arn:aws:acm:us-east-1:222233334444:certificate/0a1b2c3d-0000-0000-0000-000000000000"
    hostname        = "orders.acme.example"
  }

  assert {
    condition     = endswith(aws_lb_listener.this["HTTPS"].arn, "/https")
    error_message = "the listener with the certificate"
  }
}

run "certificate_away" {
  state_key = "certificate_away"

  override_resource {
    target = aws_lb_listener.this
    values = { arn = "arn:aws:elasticloadbalancing:us-east-1:222233334444:listener/app/api/0a1b2c3d4e5f6071/http" }
  }

  assert {
    condition     = endswith(aws_lb_listener.this["HTTP"].arn, "/http") && aws_lb_listener.this["HTTP"].port == 80 && keys(aws_lb_listener.this) == ["HTTP"]
    error_message = "a new listener without the certificate, and no other"
  }
}

run "certificate_without_a_hostname" {
  command = plan

  variables {
    certificate_arn = "arn:aws:acm:us-east-1:222233334444:certificate/0a1b2c3d-0000-0000-0000-000000000000"
  }

  expect_failures = [aws_lb_listener.this]
}

run "hostname_without_a_certificate" {
  command = plan

  variables {
    hostname = "orders.acme.example"
  }

  expect_failures = [aws_lb_listener.this]
}

run "wildcard_hostname" {
  command = plan

  variables {
    hostname = "*.acme.example"
  }

  expect_failures = [var.hostname]
}

run "clients_from_the_internet" {
  command = plan

  variables {
    client_cidrs = ["10.20.0.0/16", "0.0.0.0/0"]
  }

  expect_failures = [var.client_cidrs]
}

# 10.9.8.7/16 is written as AWS wants it, and a range the subnets already have is not repeated.
run "more_clients" {
  state_key = "more_clients"

  override_data {
    target = data.aws_subnet.this["subnet-0a1b2c3d4e5f60718"]
    values = { availability_zone = "us-east-1a", cidr_block = "10.0.1.0/24" }
  }

  override_data {
    target = data.aws_subnet.this["subnet-0b1c2d3e4f5061728"]
    values = { availability_zone = "us-east-1b", cidr_block = "10.0.2.0/24" }
  }

  override_resource {
    target = aws_security_group.load_balancer
    values = { id = "sg-01b00000000000000" }
  }

  variables {
    client_cidrs = ["10.9.8.7/16", "10.9.0.0/16", "10.0.1.0/24", "192.168.4.0/22"]
  }

  assert {
    condition = { for key, rule in aws_vpc_security_group_ingress_rule.client : key => [rule.security_group_id, rule.cidr_ipv4, rule.ip_protocol, rule.from_port, rule.to_port] } == {
      "10.9.0.0/16"    = ["sg-01b00000000000000", "10.9.0.0/16", "tcp", 80, 80]
      "192.168.4.0/22" = ["sg-01b00000000000000", "192.168.4.0/22", "tcp", 80, 80]
    }
    error_message = "the further ranges reach the load balancer, each once"
  }

  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.load_balancer) == 2
    error_message = "the subnets still do"
  }
}

run "not_a_certificate" {
  command = plan

  variables {
    certificate_arn = "arn:aws:iam::222233334444:server-certificate/api"
  }

  expect_failures = [var.certificate_arn]
}

# A load balancer takes only a certificate of its own region and account.
run "certificate_of_another_region" {
  command = plan

  variables {
    certificate_arn = "arn:aws:acm:us-west-2:222233334444:certificate/0a1b2c3d-0000-0000-0000-000000000000"
    hostname        = "orders.acme.example"
  }

  expect_failures = [aws_lb_listener.this]
}

run "certificate_of_another_account" {
  command = plan

  variables {
    certificate_arn = "arn:aws:acm:us-east-1:111122223333:certificate/0a1b2c3d-0000-0000-0000-000000000000"
    hostname        = "orders.acme.example"
  }

  expect_failures = [aws_lb_listener.this]
}

# Every role has the same mocked ARN otherwise, and a mix-up would not show.
run "roles" {
  state_key = "roles"

  override_module {
    target  = module.execution_role
    outputs = { role_arn = "arn:aws:iam::222233334444:role/execution", role_name = "execution" }
  }

  override_module {
    target  = module.task_role
    outputs = { role_arn = "arn:aws:iam::222233334444:role/task", role_name = "task" }
  }

  assert {
    condition = (
      aws_ecs_task_definition.this.execution_role_arn == "arn:aws:iam::222233334444:role/execution"
      && aws_ecs_task_definition.this.task_role_arn == "arn:aws:iam::222233334444:role/task"
      && output.role_arn == "arn:aws:iam::222233334444:role/task"
    )
    error_message = "each role in its own place, and the app's is handed on"
  }
}

run "names" {
  assert {
    condition     = [module.execution_role.role_name, module.task_role.role_name] == ["acme-orders-dev-api_exec", "acme-orders-dev-api"]
    error_message = "two roles, and the first can't be another use's: a use has no _ in its name"
  }

  assert {
    condition     = distinct([aws_ecs_service.this.name, aws_ecs_cluster.this.name, aws_ecs_task_definition.this.family, aws_lb.this.name, aws_lb_target_group.this.name]) == tolist(["acme-orders-dev-api"])
    error_message = "everything is named by the boundary's pattern"
  }
}

run "long_names_fit_the_load_balancer" {
  variables {
    context = {
      boundary   = { cloud = "aws", id = "acme-ooooooooooooooooooooooooooooooooooooooooo-dev", cloud_id = "222233334444", app = "orders", env = "dev", region = "us-east-1" }
      naming     = { pattern = "acme_ooooooooooooooooooooooooooooooooooooooooo.dev-{resource}" }
      tags       = {}
      network    = { id = "vpc-0a1b2c3d4e5f60718", subnets = ["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"] }
      guardrails = {}
    }
  }

  assert {
    condition     = can(regex("^acme-[a-z0-9-]{20}-[0-9a-f]{6}$", aws_lb.this.name)) && aws_lb_target_group.this.name == aws_lb.this.name
    error_message = "at most 32 letters, digits and hyphens, cut and hashed"
  }
}

# A load balancer takes one subnet for each zone; the containers may use them all.
run "two_subnets_share_a_zone" {
  command = plan

  override_data {
    target = data.aws_subnet.this["subnet-0a1b2c3d4e5f60718"]
    values = { availability_zone = "us-east-1a", cidr_block = "10.0.1.0/24" }
  }

  override_data {
    target = data.aws_subnet.this["subnet-0b1c2d3e4f5061728"]
    values = { availability_zone = "us-east-1b", cidr_block = "10.0.2.0/24" }
  }

  override_data {
    target = data.aws_subnet.this["subnet-0c1d2e3f405162738"]
    values = { availability_zone = "us-east-1a", cidr_block = "10.0.3.0/24" }
  }

  variables {
    context = {
      boundary   = { cloud = "aws", id = "acme-orders-dev", cloud_id = "222233334444", app = "orders", env = "dev", region = "us-east-1" }
      naming     = { pattern = "acme-orders-dev-{resource}" }
      tags       = {}
      network    = { id = "vpc-0a1b2c3d4e5f60718", subnets = ["subnet-0c1d2e3f405162738", "subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"] }
      guardrails = {}
    }
  }

  assert {
    condition     = aws_lb.this.subnets == toset(["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"]) && length(aws_ecs_service.this.network_configuration[0].subnets) == 3
    error_message = "one subnet for each zone"
  }
}

run "size_small" {
  variables {
    size = "small"
  }

  assert {
    condition     = [aws_ecs_task_definition.this.cpu, aws_ecs_task_definition.this.memory] == ["512", "1024"]
    error_message = "small is 0.5 vCPU and 1 GB"
  }
}

run "size_medium" {
  variables {
    size = "medium"
  }

  assert {
    condition     = [aws_ecs_task_definition.this.cpu, aws_ecs_task_definition.this.memory] == ["1024", "2048"]
    error_message = "medium is 1 vCPU and 2 GB"
  }
}

run "size_large" {
  variables {
    size = "large"
  }

  assert {
    condition     = [aws_ecs_task_definition.this.cpu, aws_ecs_task_definition.this.memory] == ["2048", "4096"]
    error_message = "large is 2 vCPU and 4 GB"
  }
}

run "size_unknown" {
  command = plan

  variables {
    size = "huge"
  }

  expect_failures = [var.size]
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

  expect_failures = [aws_lb.this]
}

run "two_subnets_in_one_zone" {
  command = plan

  override_data {
    target = data.aws_subnet.this["subnet-0a1b2c3d4e5f60718"]
    values = { availability_zone = "us-east-1a", cidr_block = "10.0.1.0/24" }
  }

  override_data {
    target = data.aws_subnet.this["subnet-0b1c2d3e4f5061728"]
    values = { availability_zone = "us-east-1a", cidr_block = "10.0.1.0/24" }
  }

  expect_failures = [aws_lb.this]
}

run "statements_not_a_list" {
  command = plan

  variables {
    statements = { Effect = "Allow", Action = "*", Resource = "*" }
  }

  expect_failures = [var.statements]
}
