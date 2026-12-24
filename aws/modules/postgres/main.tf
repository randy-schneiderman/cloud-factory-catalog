module "name" {
  source = "../names"

  # RDS takes lower-case letters, digits and hyphens only.
  pattern    = lower(replace(var.context.naming.pattern, "_", "-"))
  name       = var.name
  max_length = 63
}

locals {
  # RDS takes no two hyphens in a row, which a name may have. The hash keeps a--b apart from a-b.
  name = module.name.value
  identifier = !strcontains(local.name, "--") ? local.name : format("%s-%s",
    trimsuffix(substr(replace(local.name, "/-+/", "-"), 0, 56), "-"),
    substr(sha256(local.name), 0, 6),
  )

  # The major version of PostgreSQL. Its parameter group is named for it.
  major = "17"

  classes = {
    small  = "db.t4g.small"
    medium = "db.m7g.large"
    large  = "db.m7g.xlarge"
  }
}

data "aws_subnet" "this" {
  for_each = toset(var.context.network.subnets)

  id = each.value
}

resource "aws_db_subnet_group" "this" {
  name        = local.identifier
  description = "Subnets of the database ${local.identifier}."
  subnet_ids  = var.context.network.subnets

  lifecycle {
    precondition {
      condition     = length(distinct([for subnet in data.aws_subnet.this : subnet.availability_zone])) >= 2
      error_message = "The database ${var.name} needs subnets in two zones, and the network has them in ${length(distinct([for subnet in data.aws_subnet.this : subnet.availability_zone]))}. Ask the network team to share a subnet in another zone."
    }
  }
}

# In the company's shared network, but owned by this account: a group of the network's owner cannot
# be used here. It has no way out.
resource "aws_security_group" "this" {
  # The prefix keeps it apart from the service's group of the same use.
  name        = "database-${local.identifier}"
  description = "Who may reach the database ${local.identifier}."
  vpc_id      = var.context.network.id
}

resource "aws_vpc_security_group_ingress_rule" "client" {
  security_group_id            = aws_security_group.this.id
  description                  = "PostgreSQL from the client of ${local.identifier}"
  referenced_security_group_id = var.client_security_group_id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

# Whoever reads the log must not find the app's data there. By default PostgreSQL writes a failed
# statement with its text, and details that hold values.
resource "aws_db_parameter_group" "this" {
  name        = "${local.identifier}-pg${local.major}"
  description = "Settings of the database ${local.identifier}."
  family      = "postgres${local.major}"

  parameter {
    name  = "log_min_error_statement"
    value = "panic"
  }

  parameter {
    name  = "log_error_verbosity"
    value = "terse"
  }

  # Another family makes another group, and AWS keeps one that a server uses.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_db_instance" "this" {
  identifier     = local.identifier
  engine         = "postgres"
  engine_version = local.major
  instance_class = local.classes[var.size]
  db_name        = "app"
  username       = "app"

  # RDS makes the password, keeps it in Secrets Manager and changes it every 7 days.
  manage_master_user_password = true

  storage_type          = "gp3"
  allocated_storage     = 20
  max_allocated_storage = 200
  # Both are said, though one is the default: the account's guardrails read them from the request.
  storage_encrypted   = true
  publicly_accessible = false

  parameter_group_name   = aws_db_parameter_group.this.name
  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.this.id]
  multi_az               = var.high_availability
  # Changes that restart it wait for the maintenance window.
  apply_immediately = false

  backup_retention_period   = var.backup_days
  copy_tags_to_snapshot     = true
  delete_automated_backups  = false
  deletion_protection       = true
  skip_final_snapshot       = false
  final_snapshot_identifier = "${local.identifier}-final"

  lifecycle {
    precondition {
      condition     = can(regex("^[a-z][a-z0-9-]*[a-z0-9]$", local.identifier))
      error_message = "${local.identifier} is not a name RDS takes: lower-case letters, digits and hyphens, a letter first. Check the naming pattern."
    }
  }
}
