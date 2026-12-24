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
  name                     = "api"
  size                     = "small"
  backup_days              = 7
  high_availability        = false
  client_security_group_id = "sg-0c11e47000000000a"
}

run "private" {
  state_key = "private"

  override_resource {
    target = aws_security_group.this
    values = { id = "sg-0da7aba5e0000000b" }
  }

  assert {
    condition     = aws_db_instance.this.publicly_accessible == false
    error_message = "the database has no public address"
  }

  assert {
    condition     = aws_db_instance.this.vpc_security_group_ids == toset(["sg-0da7aba5e0000000b"])
    error_message = "the database is in its own security group and no other"
  }

  assert {
    condition = (
      aws_vpc_security_group_ingress_rule.client.security_group_id == "sg-0da7aba5e0000000b"
      && aws_vpc_security_group_ingress_rule.client.referenced_security_group_id == "sg-0c11e47000000000a"
      && aws_vpc_security_group_ingress_rule.client.ip_protocol == "tcp"
      && aws_vpc_security_group_ingress_rule.client.from_port == 5432
      && aws_vpc_security_group_ingress_rule.client.to_port == 5432
      && aws_vpc_security_group_ingress_rule.client.cidr_ipv4 == null
      && aws_vpc_security_group_ingress_rule.client.cidr_ipv6 == null
      && aws_vpc_security_group_ingress_rule.client.prefix_list_id == null
    )
    error_message = "the only way in is port 5432 from the client's security group"
  }

  # A rule written into the group itself would not show above.
  assert {
    condition     = length(aws_security_group.this.ingress) == 0
    error_message = "no other way in"
  }

  assert {
    condition = (
      aws_db_subnet_group.this.subnet_ids == toset(["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"])
      && aws_db_instance.this.db_subnet_group_name == "acme-orders-dev-api"
      && aws_security_group.this.vpc_id == "vpc-0a1b2c3d4e5f60718"
    )
    error_message = "the database is in the company's network"
  }
}

run "protected" {
  assert {
    condition     = aws_db_instance.this.storage_encrypted == true
    error_message = "stored data is encrypted"
  }

  assert {
    condition = (
      aws_db_instance.this.deletion_protection == true
      && aws_db_instance.this.skip_final_snapshot == false
      && aws_db_instance.this.final_snapshot_identifier == "acme-orders-dev-api-final"
      && aws_db_instance.this.delete_automated_backups == false
    )
    error_message = "the database is not deleted by a plan, nor its backups with it"
  }

  assert {
    condition     = aws_db_instance.this.backup_retention_period == 7 && aws_db_instance.this.multi_az == false
    error_message = "backups and standby as asked"
  }
}

run "log" {
  assert {
    condition = { for parameter in aws_db_parameter_group.this.parameter : parameter.name => parameter.value } == {
      log_min_error_statement = "panic"
      log_error_verbosity     = "terse"
    }
    error_message = "a failed statement and the values in its details stay out of the log"
  }

  assert {
    condition     = aws_db_instance.this.parameter_group_name == aws_db_parameter_group.this.name
    error_message = "the server uses these parameters"
  }

  # The name carries the major version: a later one can then be made beside this one, which is in use.
  assert {
    condition     = aws_db_parameter_group.this.family == "postgres${aws_db_instance.this.engine_version}" && aws_db_parameter_group.this.name == "acme-orders-dev-api-pg${aws_db_instance.this.engine_version}"
    error_message = "the group is for the server's major version"
  }
}

run "secret" {
  state_key = "secret"

  override_resource {
    target = aws_db_instance.this
    values = {
      address = "acme-orders-dev-api.example.us-east-1.rds.amazonaws.com"
      master_user_secret = [{
        kms_key_id    = "arn:aws:kms:us-east-1:222233334444:key/0a1b2c3d-0000-0000-0000-000000000000"
        secret_arn    = "arn:aws:secretsmanager:us-east-1:222233334444:secret:rds!db-one"
        secret_status = "active"
      }]
    }
  }

  assert {
    condition     = aws_db_instance.this.manage_master_user_password == true
    error_message = "RDS makes the password and keeps it in Secrets Manager"
  }

  assert {
    condition     = aws_db_instance.this.password == null && aws_db_instance.this.password_wo_version == null
    error_message = "no password passes through Terraform"
  }

  assert {
    condition     = output.secret_arn == "arn:aws:secretsmanager:us-east-1:222233334444:secret:rds!db-one" && output.host == "acme-orders-dev-api.example.us-east-1.rds.amazonaws.com"
    error_message = "the secret's ARN and the host are handed on"
  }

  assert {
    condition     = output.database == aws_db_instance.this.db_name && output.user == aws_db_instance.this.username
    error_message = "the names handed on are those of the database"
  }
}

run "small" {
  assert {
    condition     = aws_db_instance.this.instance_class == "db.t4g.small" && aws_db_instance.this.engine == "postgres" && aws_db_instance.this.engine_version == "17"
    error_message = "small, on PostgreSQL 17"
  }

  assert {
    condition     = aws_db_instance.this.storage_type == "gp3" && aws_db_instance.this.allocated_storage == 20 && aws_db_instance.this.max_allocated_storage == 200
    error_message = "storage starts at 20 GB and grows to 200 GB"
  }

  assert {
    condition     = aws_db_instance.this.apply_immediately == false
    error_message = "a change that restarts the database waits for the maintenance window"
  }
}

run "medium" {
  variables {
    size = "medium"
  }

  assert {
    condition     = aws_db_instance.this.instance_class == "db.m7g.large"
    error_message = "medium"
  }
}

run "large" {
  variables {
    size              = "large"
    backup_days       = 35
    high_availability = true
  }

  assert {
    condition     = aws_db_instance.this.instance_class == "db.m7g.xlarge"
    error_message = "large"
  }

  assert {
    condition     = aws_db_instance.this.backup_retention_period == 35 && aws_db_instance.this.multi_az == true
    error_message = "backups and standby as asked"
  }
}

run "size_unknown" {
  command = plan

  variables {
    size = "huge"
  }

  expect_failures = [var.size]
}

run "no_backups" {
  command = plan

  variables {
    backup_days = 0
  }

  expect_failures = [var.backup_days]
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

  expect_failures = [aws_db_subnet_group.this]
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

  expect_failures = [aws_db_subnet_group.this]
}

run "long_names_fit_rds" {
  variables {
    context = {
      boundary   = { cloud = "aws", id = "acme-ooooooooooooooooooooooooooooooooooooooooo-dev", cloud_id = "222233334444", app = "orders", env = "dev", region = "us-east-1" }
      naming     = { pattern = "acme-ooooooooooooooooooooooooooooooooooooooooo-dev-{resource}" }
      tags       = {}
      network    = { id = "vpc-0a1b2c3d4e5f60718", subnets = ["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"] }
      guardrails = {}
    }
    name = "a-long-name-of-a-use"
  }

  assert {
    condition     = length(aws_db_instance.this.identifier) <= 63 && can(regex("-[0-9a-f]{6}$", aws_db_instance.this.identifier))
    error_message = "identifiers are at most 63 characters, cut and hashed"
  }
}

# RDS refuses two hyphens in a row, which the setting `name` allows.
run "double_hyphens" {
  variables {
    name = "a--b"
  }

  assert {
    condition     = can(regex("^acme-orders-dev-a-b-[0-9a-f]{6}$", aws_db_instance.this.identifier))
    error_message = "one hyphen, and a hash that keeps a--b apart from a-b"
  }
}

run "underscores_and_capitals" {
  variables {
    context = {
      boundary   = { cloud = "aws", id = "acme-orders-dev", cloud_id = "222233334444", app = "orders", env = "dev", region = "us-east-1" }
      naming     = { pattern = "Acme_orders_dev_{resource}" }
      tags       = {}
      network    = { id = "vpc-0a1b2c3d4e5f60718", subnets = ["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"] }
      guardrails = {}
    }
  }

  assert {
    condition     = aws_db_instance.this.identifier == "acme-orders-dev-api"
    error_message = "lower case and hyphens only"
  }
}

run "name_rds_refuses" {
  command = plan

  variables {
    context = {
      boundary   = { cloud = "aws", id = "acme-orders-dev", cloud_id = "222233334444", app = "orders", env = "dev", region = "us-east-1" }
      naming     = { pattern = "acme.orders.{resource}" }
      tags       = {}
      network    = { id = "vpc-0a1b2c3d4e5f60718", subnets = ["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"] }
      guardrails = {}
    }
  }

  expect_failures = [aws_db_instance.this]
}
