# 64 is the longest role name, 50 the longest name of a backup vault, plan or selection.
module "name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 64
}

module "backup_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 50
}

locals {
  account_id = var.context.boundary.cloud_id

  instance_types = {
    small  = "t3.small"
    medium = "m7i.large"
    large  = "m7i.xlarge"
  }

  # The snapshot policy and the backup selection both find the VM by this tag.
  tag = "vm-backup"

  # Session Manager's AWS policy also reads every parameter in Parameter Store, where an account
  # keeps configuration and often secrets. The account's own are denied: sessions need none.
  instance_statements = [{
    Effect   = "Deny"
    Action   = "ssm:GetParameter*"
    Resource = "arn:aws:ssm:*:${local.account_id}:parameter/*"
  }]

  # Session Manager, and nothing else.
  instance_policies = ["arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"]

  backup_policies = [
    "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForBackup",
    "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForRestores",
  ]

  backup_statements = [
    # A restore that gives the new VM the old one's role passes that role to EC2.
    {
      Effect    = "Allow"
      Action    = "iam:PassRole"
      Resource  = module.instance_role.role_arn
      Condition = { StringEquals = { "iam:PassedToService" = "ec2.amazonaws.com" } }
    },
    # AWS Backup deletes recovery points through its service-linked role, which may not exist yet.
    {
      Effect    = "Allow"
      Action    = "iam:CreateServiceLinkedRole"
      Resource  = "arn:aws:iam::${local.account_id}:role/aws-service-role/backup.amazonaws.com/*"
      Condition = { StringEquals = { "iam:AWSServiceName" = "backup.amazonaws.com" } }
    },
  ]

  snapshot_policies = ["arn:aws:iam::aws:policy/service-role/AWSDataLifecycleManagerServiceRole"]

  # The shortest retention the locked vault accepts for a new backup: the least backup_days. How
  # long a backup cannot be deleted is its own retention, backup_days.
  locked_days = 7
}

# Canonical publishes the ID of its newest Ubuntu 24.04 LTS image here.
data "aws_ssm_parameter" "image" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

# The role names cannot clash with another use's: a name holds no underscore.
module "instance_role" {
  source = "../../modules/workload-role"

  context             = var.context
  name                = var.name
  services            = ["ec2.amazonaws.com"]
  statements          = local.instance_statements
  managed_policy_arns = local.instance_policies
}

module "backup_role" {
  source = "../../modules/workload-role"

  context             = var.context
  name                = "${var.name}_backup"
  services            = ["backup.amazonaws.com"]
  statements          = local.backup_statements
  managed_policy_arns = local.backup_policies
}

module "snapshot_role" {
  source = "../../modules/workload-role"

  context             = var.context
  name                = "${var.name}_snapshots"
  services            = ["dlm.amazonaws.com"]
  managed_policy_arns = local.snapshot_policies
}

resource "aws_iam_instance_profile" "this" {
  name = module.name.value
  role = module.instance_role.role_name
}

# No inbound rule: an empty list, so that a run also removes one added by hand.
resource "aws_security_group" "this" {
  name        = module.name.value
  description = "VM with no inbound access"
  vpc_id      = var.context.network.id
  ingress     = []

  egress {
    description = "Everything out: Session Manager, system updates and what the VM calls"
    protocol    = "-1"
    from_port   = 0
    to_port     = 0
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = module.name.value }
}

# Backups. A vault that holds recovery points cannot be deleted.
resource "aws_backup_vault" "this" {
  name          = module.backup_name.value
  force_destroy = false

  lifecycle {
    # Another name would replace the vault: the plan is refused before anything changes.
    prevent_destroy = true
  }

  # AWS Backup deletes an expired recovery point with the role that made it, so the role stays as
  # long as the vault does.
  depends_on = [module.backup_role]
}

# Governance mode: no recovery point is deleted before it expires unless someone takes the lock off
# first. Never add changeable_for_days: that is compliance mode, which nobody can undo.
resource "aws_backup_vault_lock_configuration" "this" {
  backup_vault_name  = aws_backup_vault.this.id
  min_retention_days = local.locked_days
}

resource "aws_backup_plan" "this" {
  name = module.backup_name.value

  rule {
    rule_name         = "daily"
    target_vault_name = aws_backup_vault.this.id
    schedule          = "cron(0 0 * * ? *)"

    lifecycle {
      delete_after = var.backup_days
    }
  }

  # No backup is made before the vault is locked.
  depends_on = [aws_backup_vault_lock_configuration.this]
}

# Which VM: not by its ARN, which would turn the order round. The VM depends on the selection.
resource "aws_backup_selection" "this" {
  name         = module.backup_name.value
  plan_id      = aws_backup_plan.this.id
  iam_role_arn = module.backup_role.role_arn

  # Naming the resource type backs instances up whatever the region's service opt-in says. A
  # selection by tags alone obeys it, and would then quietly back up nothing. Not proven live.
  resources = ["arn:aws:ec2:*:*:instance/*"]

  # A condition narrows the resources to this item's VM. A selection_tag would add to them instead.
  condition {
    string_equals {
      key   = "aws:ResourceTag/${local.tag}"
      value = module.name.value
    }
  }
}

# Snapshots: quick to restore, kept a few days.
resource "aws_dlm_lifecycle_policy" "this" {
  description        = "Daily snapshots of ${module.name.value}"
  execution_role_arn = module.snapshot_role.role_arn
  state              = "ENABLED"

  policy_details {
    resource_types = ["INSTANCE"]
    target_tags    = { (local.tag) = module.name.value }

    schedule {
      name      = "daily"
      copy_tags = true

      create_rule {
        interval      = 24
        interval_unit = "HOURS"
        times         = ["22:00"]
      }

      retain_rule {
        interval      = var.snapshot_days
        interval_unit = "DAYS"
      }
    }
  }

  tags = { Name = module.name.value }
}

resource "aws_instance" "this" {
  ami                         = data.aws_ssm_parameter.image.insecure_value
  instance_type               = local.instance_types[var.size]
  subnet_id                   = var.context.network.subnets[0]
  vpc_security_group_ids      = [aws_security_group.this.id]
  associate_public_ip_address = false
  iam_instance_profile        = aws_iam_instance_profile.this.name
  disable_api_termination     = true
  # cloud-init runs it at the first start only.
  user_data = var.cloud_init

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
    # The role's credentials do not reach a container behind the machine's own network.
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_size = var.disk_gb
    volume_type = "gp3"
    encrypted   = true
    tags        = { Name = module.name.value }
  }

  tags = {
    Name        = module.name.value
    (local.tag) = module.name.value
  }

  lifecycle {
    # A change that would replace the VM, and with it its disk, is refused at plan time.
    prevent_destroy = true
    # A newer image, or another order of the network's subnets, must not replace the VM. New user
    # data would stop and start the VM, and cloud-init would not run it again.
    ignore_changes = [ami, subnet_id, user_data]
  }

  # Also for removal: it stops at the VM's termination protection, and everything the VM depends on
  # stays, its backups and snapshots included.
  depends_on = [aws_backup_selection.this, aws_dlm_lifecycle_policy.this]
}
