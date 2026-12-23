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

run "service" {
  state_key = "service"

  override_resource {
    target = aws_security_group.this
    values = { id = "sg-0c11e47000000000a" }
  }

  assert {
    condition = (
      aws_ecs_express_gateway_service.this.primary_container[0].image == "registry.example.com/orders:1"
      && aws_ecs_express_gateway_service.this.primary_container[0].container_port == 8080
      && aws_ecs_express_gateway_service.this.health_check_path == "/health"
    )
    error_message = "the app's own image, port and health path"
  }

  assert {
    condition     = { for e in aws_ecs_express_gateway_service.this.primary_container[0].environment : e.name => e.value } == { LOG_LEVEL = "info", DATABASE_AUTH = "secret" }
    error_message = "the variables reach the container"
  }

  assert {
    condition = (
      aws_ecs_express_gateway_service.this.network_configuration[0].subnets == toset(["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"])
      && aws_ecs_express_gateway_service.this.network_configuration[0].security_groups == toset(["sg-0c11e47000000000a"])
      && aws_security_group.this.vpc_id == "vpc-0a1b2c3d4e5f60718"
      && output.security_group_id == "sg-0c11e47000000000a"
    )
    error_message = "the service is in the company's network, in its own security group"
  }

  assert {
    condition     = aws_ecs_express_gateway_service.this.service_name == "acme-orders-dev-api" && aws_ecs_express_gateway_service.this.cluster == "acme-orders-dev-api"
    error_message = "named by the boundary's pattern, in its own cluster"
  }

  assert {
    condition     = aws_ecs_express_gateway_service.this.primary_container[0].aws_logs_configuration[0].log_group == aws_cloudwatch_log_group.this.name && aws_cloudwatch_log_group.this.retention_in_days == 30
    error_message = "logs go to a group that does not keep them for ever"
  }
}

run "more_security_groups" {
  state_key = "more_security_groups"

  override_resource {
    target = aws_security_group.this
    values = { id = "sg-0c11e47000000000a" }
  }

  variables {
    security_group_ids = ["sg-0e000000000000000"]
  }

  assert {
    condition     = aws_ecs_express_gateway_service.this.network_configuration[0].security_groups == toset(["sg-0c11e47000000000a", "sg-0e000000000000000"])
    error_message = "further groups come beside its own"
  }
}

# Every role has the same mocked ARN otherwise, and a mix-up would not show.
run "roles" {
  state_key = "roles"

  override_module {
    target  = module.execution_role
    outputs = { role_arn = "arn:aws:iam::222233334444:role/execution", role_name = "execution" }
  }

  override_module {
    target  = module.infrastructure_role
    outputs = { role_arn = "arn:aws:iam::222233334444:role/infrastructure", role_name = "infrastructure" }
  }

  override_module {
    target  = module.task_role
    outputs = { role_arn = "arn:aws:iam::222233334444:role/task", role_name = "task" }
  }

  assert {
    condition = (
      aws_ecs_express_gateway_service.this.execution_role_arn == "arn:aws:iam::222233334444:role/execution"
      && aws_ecs_express_gateway_service.this.infrastructure_role_arn == "arn:aws:iam::222233334444:role/infrastructure"
      && aws_ecs_express_gateway_service.this.task_role_arn == "arn:aws:iam::222233334444:role/task"
      && output.role_arn == "arn:aws:iam::222233334444:role/task"
    )
    error_message = "each role in its own place, and the app's is handed on"
  }
}

run "role_names" {
  assert {
    condition     = [module.execution_role.role_name, module.infrastructure_role.role_name, module.task_role.role_name] == ["acme-orders-dev-api-exec", "acme-orders-dev-api-infra", "acme-orders-dev-api"]
    error_message = "three roles, named by the boundary's pattern"
  }
}

run "sizes_small" {
  assert {
    condition     = [aws_ecs_express_gateway_service.this.cpu, aws_ecs_express_gateway_service.this.memory] == ["512", "1024"]
    error_message = "small is 0.5 vCPU and 1 GB"
  }
}

run "sizes_medium" {
  variables {
    size = "medium"
  }

  assert {
    condition     = [aws_ecs_express_gateway_service.this.cpu, aws_ecs_express_gateway_service.this.memory] == ["1024", "2048"]
    error_message = "medium is 1 vCPU and 2 GB"
  }
}

run "sizes_large" {
  variables {
    size = "large"
  }

  assert {
    condition     = [aws_ecs_express_gateway_service.this.cpu, aws_ecs_express_gateway_service.this.memory] == ["2048", "4096"]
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

run "url" {
  state_key = "url"

  override_resource {
    target = aws_ecs_express_gateway_service.this
    values = { ingress_paths = [{ access_type = "PRIVATE", endpoint = "api.example.on.aws" }] }
  }

  assert {
    condition     = output.url == "https://api.example.on.aws"
    error_message = "the address is given with https"
  }
}

run "url_with_https_already" {
  state_key = "url_with_https_already"

  override_resource {
    target = aws_ecs_express_gateway_service.this
    values = { ingress_paths = [{ access_type = "PRIVATE", endpoint = "https://api.example.on.aws/" }] }
  }

  assert {
    condition     = output.url == "https://api.example.on.aws"
    error_message = "https is not doubled"
  }
}

# Express Mode chooses the kind of load balancer itself, from the subnets.
run "public_load_balancer" {
  state_key = "public_load_balancer"

  override_resource {
    target = aws_ecs_express_gateway_service.this
    values = { ingress_paths = [{ access_type = "PUBLIC", endpoint = "api.example.on.aws" }] }
  }

  expect_failures = [aws_ecs_express_gateway_service.this]
}

run "subnet_with_public_addresses" {
  command = plan

  override_data {
    target = data.aws_subnet.this["subnet-0b1c2d3e4f5061728"]
    values = { availability_zone = "us-east-1b", map_public_ip_on_launch = true }
  }

  expect_failures = [aws_ecs_express_gateway_service.this]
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

  expect_failures = [aws_ecs_express_gateway_service.this]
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

  expect_failures = [aws_ecs_express_gateway_service.this]
}

run "statements_not_a_list" {
  command = plan

  variables {
    statements = { Effect = "Allow", Action = "*", Resource = "*" }
  }

  expect_failures = [var.statements]
}
