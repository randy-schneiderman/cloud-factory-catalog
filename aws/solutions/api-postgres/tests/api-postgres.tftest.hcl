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
  image = "registry.example.com/orders:1"
}

# What is inside the two modules is tested there. Here: what this solution passes between them.
run "secret" {
  state_key = "secret"

  override_module {
    target = module.postgres
    outputs = {
      host       = "db.example.internal"
      database   = "orders"
      user       = "orders_user"
      secret_arn = "arn:aws:secretsmanager:us-east-1:222233334444:secret:rds!db-one"
    }
  }

  assert {
    condition = local.statements == [{
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue"]
      Resource = ["arn:aws:secretsmanager:us-east-1:222233334444:secret:rds!db-one"]
    }]
    error_message = "the service may read the database's secret and nothing else"
  }
}

run "env" {
  state_key = "env"

  override_module {
    target = module.postgres
    outputs = {
      host       = "db.example.internal"
      database   = "orders"
      user       = "orders_user"
      secret_arn = "arn:aws:secretsmanager:us-east-1:222233334444:secret:rds!db-one"
    }
  }

  variables {
    variables = { LOG_LEVEL = "info" }
  }

  assert {
    condition = local.variables == {
      LOG_LEVEL       = "info"
      DATABASE_HOST   = "db.example.internal"
      DATABASE_NAME   = "orders"
      DATABASE_USER   = "orders_user"
      DATABASE_AUTH   = "secret"
      DATABASE_SECRET = "arn:aws:secretsmanager:us-east-1:222233334444:secret:rds!db-one"
    }
    error_message = "the app is told how to reach the database, and never the password"
  }

  assert {
    condition     = output.database_host == "db.example.internal" && output.database_name == "orders"
    error_message = "the outputs describe the database"
  }
}

run "outputs" {
  state_key = "outputs"

  override_module {
    target = module.service
    outputs = {
      url               = "https://api.example.on.aws"
      role_arn          = "arn:aws:iam::222233334444:role/task"
      security_group_id = "sg-0c11e47000000000a"
    }
  }

  assert {
    condition     = output.url == "https://api.example.on.aws" && output.service_identity == "arn:aws:iam::222233334444:role/task"
    error_message = "the address and the identity of the service"
  }
}

run "reserved" {
  command = plan

  variables {
    variables = { DATABASE_HOST = "x" }
  }

  expect_failures = [var.variables]
}

# A wired value is unknown when the factory checks the spec, so the variables repeat the rules.
run "wired" {
  command = plan

  variables {
    size = "huge"
  }

  expect_failures = [var.size]
}

run "not_a_certificate" {
  command = plan

  variables {
    certificate_arn = "arn:aws:acm:us-east-1:222233334444:certificate/"
  }

  expect_failures = [var.certificate_arn]
}

# Shows that the certificate reaches the load balancer: the address changes with it.
run "https" {
  state_key = "https"

  variables {
    certificate_arn = "arn:aws:acm:us-east-1:222233334444:certificate/0a1b2c3d-0000-0000-0000-000000000000"
    hostname        = "orders.acme.example"
  }

  assert {
    condition     = output.url == "https://orders.acme.example"
    error_message = "with a certificate the API speaks HTTPS"
  }
}

run "http" {
  state_key = "http"

  assert {
    condition     = startswith(output.url, "http://")
    error_message = "without one it speaks plain HTTP, and says so"
  }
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
    client_cidrs = ["0.0.0.0/0"]
  }

  expect_failures = [var.client_cidrs]
}

# Every setting differs from its default, so that wiring.yaml sees one that is dropped or swapped.
run "wired_settings" {
  state_key = "wired_settings"

  override_resource {
    target = module.service.aws_security_group.this
    values = { id = "sg-0c11e47000000000a" }
  }

  override_resource {
    target = module.service.aws_security_group.load_balancer
    values = { id = "sg-01b00000000000000" }
  }

  override_resource {
    target = module.postgres.aws_db_instance.this
    values = {
      address = "db.example.internal"
      master_user_secret = [{
        kms_key_id    = "arn:aws:kms:us-east-1:222233334444:key/0a1b2c3d-0000-0000-0000-000000000000"
        secret_arn    = "arn:aws:secretsmanager:us-east-1:222233334444:secret:rds!db-one"
        secret_status = "active"
      }]
    }
  }

  variables {
    name              = "orders"
    image             = "registry.example.com/orders:2"
    port              = 9090
    health_path       = "/ready"
    variables         = { LOG_LEVEL = "debug" }
    size              = "medium"
    backup_days       = 14
    high_availability = true
    certificate_arn   = "arn:aws:acm:us-east-1:222233334444:certificate/0a1b2c3d-0000-0000-0000-000000000000"
    hostname          = "orders.acme.example"
    client_cidrs      = ["10.20.0.0/16"]
  }

  assert {
    condition     = output.url == "https://orders.acme.example"
    error_message = "the address is the host name given"
  }
}
