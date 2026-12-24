mock_provider "aws" {
  source = "../../mocks"
}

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
}

# Every role has the same ARN in the mocks. Here each has its own, so a swap shows.
override_module {
  target = module.instance_role
  outputs = {
    role_arn  = "arn:aws:iam::222233334444:role/instance"
    role_name = "instance"
  }
}

override_module {
  target = module.backup_role
  outputs = {
    role_arn  = "arn:aws:iam::222233334444:role/backup"
    role_name = "backup"
  }
}

override_module {
  target = module.snapshot_role
  outputs = {
    role_arn  = "arn:aws:iam::222233334444:role/snapshots"
    role_name = "snapshots"
  }
}

run "machine" {
  assert {
    condition     = aws_instance.this.associate_public_ip_address == false
    error_message = "the VM gets no public address"
  }

  assert {
    condition     = aws_instance.this.metadata_options[0].http_tokens == "required" && aws_instance.this.metadata_options[0].http_endpoint == "enabled"
    error_message = "IMDSv2 is required"
  }

  assert {
    condition     = aws_instance.this.root_block_device[0].encrypted == true && aws_instance.this.root_block_device[0].volume_size == 50
    error_message = "the root volume is encrypted and disk_gb large"
  }

  assert {
    condition     = aws_instance.this.instance_type == "t3.small"
    error_message = "small is t3.small"
  }

  assert {
    condition     = aws_instance.this.subnet_id == "subnet-0a1b2c3d4e5f60718"
    error_message = "the VM is in the network's first subnet"
  }

  assert {
    condition     = aws_instance.this.disable_api_termination == true
    error_message = "the VM is protected from termination"
  }

  assert {
    condition     = data.aws_ssm_parameter.image.name == "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id" && aws_instance.this.ami == "ami-0123456789abcdef0"
    error_message = "the image is Canonical's current Ubuntu 24.04 LTS"
  }

  assert {
    condition     = aws_iam_instance_profile.this.role == "instance" && aws_instance.this.iam_instance_profile == aws_iam_instance_profile.this.name
    error_message = "the VM runs as its own role"
  }

  assert {
    condition     = local.instance_policies == ["arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"]
    error_message = "the VM's role allows Session Manager and nothing else"
  }

  assert {
    condition     = output.instance_id == aws_instance.this.id && output.private_ip == aws_instance.this.private_ip && output.instance_identity == "arn:aws:iam::222233334444:role/instance"
    error_message = "the outputs describe the VM"
  }
}

run "hardening" {
  assert {
    condition     = aws_instance.this.metadata_options[0].http_put_response_hop_limit == 1
    error_message = "the role's credentials do not leave the machine through a container's network"
  }

  assert {
    condition     = aws_dlm_lifecycle_policy.this.policy_details[0].resource_types == tolist(["INSTANCE"])
    error_message = "snapshots are of all the VM's disks, found by the VM's tag"
  }

  assert {
    condition     = aws_dlm_lifecycle_policy.this.policy_details[0].schedule[0].copy_tags == true && aws_instance.this.root_block_device[0].tags.Name == "acme-orders-dev-vm"
    error_message = "a snapshot carries the disk's Name, by which it is found"
  }

  assert {
    condition = [for rule in aws_security_group.this.egress : [rule.protocol, rule.from_port, rule.to_port, rule.cidr_blocks]] == [
      ["-1", 0, 0, tolist(["0.0.0.0/0"])],
    ]
    error_message = "one rule out, to everywhere: without it Session Manager and updates stop"
  }
}

# The mocks fill an unset key_name with random text, so here they give an empty one. A key_name
# that the module sets wins over it.
run "no_key" {
  state_key = "no_key"

  override_resource {
    target = aws_instance.this
    values = { key_name = "" }
  }

  assert {
    condition     = aws_instance.this.key_name == ""
    error_message = "no SSH key: sign-in is through Session Manager"
  }
}

run "no_way_in" {
  assert {
    condition     = length(aws_security_group.this.ingress) == 0
    error_message = "no inbound rule"
  }

  assert {
    condition     = aws_security_group.this.vpc_id == "vpc-0a1b2c3d4e5f60718" && aws_instance.this.vpc_security_group_ids == toset([aws_security_group.this.id])
    error_message = "the VM has only its own security group, in the company's VPC"
  }
}

run "backups" {
  assert {
    condition     = one(aws_backup_plan.this.rule).lifecycle[0].delete_after == 30 && one(aws_backup_plan.this.rule).schedule == "cron(0 0 * * ? *)"
    error_message = "a daily backup, kept for backup_days"
  }

  assert {
    condition     = one(aws_backup_plan.this.rule).target_vault_name == aws_backup_vault.this.id && aws_backup_selection.this.plan_id == aws_backup_plan.this.id
    error_message = "the plan backs up into the item's vault, and the selection belongs to it"
  }

  # Naming the resource type gets instances backed up whatever the region's service opt-in says.
  # Conditions narrow resources (AND); a selection_tag would add to them (OR).
  assert {
    condition     = aws_backup_selection.this.resources == toset(["arn:aws:ec2:*:*:instance/*"]) && length(aws_backup_selection.this.selection_tag) == 0
    error_message = "the selection names EC2 instances, and no tag selection adds anything else"
  }

  assert {
    condition = [for c in aws_backup_selection.this.condition : [for e in c.string_equals : [e.key, e.value]]] == [
      [["aws:ResourceTag/vm-backup", "acme-orders-dev-vm"]],
    ] && aws_instance.this.tags["vm-backup"] == "acme-orders-dev-vm"
    error_message = "of the instances, only this item's VM is backed up"
  }

  assert {
    condition     = one(aws_backup_plan.this.rule).lifecycle[0].cold_storage_after == null
    error_message = "no cold storage: it keeps a backup for at least 90 days more and slows a restore"
  }

  assert {
    condition     = aws_backup_selection.this.iam_role_arn == "arn:aws:iam::222233334444:role/backup"
    error_message = "AWS Backup uses the backup role"
  }

  assert {
    condition     = aws_backup_vault.this.force_destroy == false
    error_message = "a vault that holds recovery points is not deleted"
  }

  assert {
    condition     = aws_backup_vault_lock_configuration.this.min_retention_days == 7 && aws_backup_vault_lock_configuration.this.changeable_for_days == null && aws_backup_vault_lock_configuration.this.backup_vault_name == aws_backup_vault.this.id
    error_message = "the vault is locked in governance mode, never in compliance mode, which nobody can undo"
  }

  assert {
    condition = local.backup_policies == [
      "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForBackup",
      "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForRestores",
    ]
    error_message = "the backup role can back up and restore"
  }

  assert {
    condition = local.backup_statements == [
      {
        Effect    = "Allow"
        Action    = "iam:PassRole"
        Resource  = "arn:aws:iam::222233334444:role/instance"
        Condition = { StringEquals = { "iam:PassedToService" = "ec2.amazonaws.com" } }
      },
      {
        Effect    = "Allow"
        Action    = "iam:CreateServiceLinkedRole"
        Resource  = "arn:aws:iam::222233334444:role/aws-service-role/backup.amazonaws.com/*"
        Condition = { StringEquals = { "iam:AWSServiceName" = "backup.amazonaws.com" } }
      },
    ]
    error_message = "a restore may pass the VM's role to EC2 and no other role"
  }
}

run "snapshots" {
  assert {
    condition     = aws_dlm_lifecycle_policy.this.policy_details[0].schedule[0].retain_rule[0].interval == 2 && aws_dlm_lifecycle_policy.this.policy_details[0].schedule[0].retain_rule[0].interval_unit == "DAYS"
    error_message = "snapshots are kept for snapshot_days"
  }

  assert {
    condition     = aws_dlm_lifecycle_policy.this.state == "ENABLED" && aws_dlm_lifecycle_policy.this.policy_details[0].schedule[0].create_rule[0].interval == 24
    error_message = "a snapshot every day"
  }

  assert {
    condition     = aws_dlm_lifecycle_policy.this.policy_details[0].target_tags == tomap({ "vm-backup" = "acme-orders-dev-vm" }) && aws_instance.this.tags["vm-backup"] == "acme-orders-dev-vm"
    error_message = "snapshots of this item's VM"
  }

  assert {
    condition     = aws_dlm_lifecycle_policy.this.execution_role_arn == "arn:aws:iam::222233334444:role/snapshots"
    error_message = "DLM uses the snapshot role"
  }

  assert {
    condition     = local.snapshot_policies == ["arn:aws:iam::aws:policy/service-role/AWSDataLifecycleManagerServiceRole"]
    error_message = "the snapshot role has the DLM policy"
  }
}

run "settings" {
  state_key = "settings"

  variables {
    name          = "build"
    size          = "large"
    disk_gb       = 200
    backup_days   = 90
    snapshot_days = 5
  }

  assert {
    condition     = aws_instance.this.instance_type == "m7i.xlarge" && aws_instance.this.root_block_device[0].volume_size == 200
    error_message = "size and disk_gb"
  }

  assert {
    condition     = one(aws_backup_plan.this.rule).lifecycle[0].delete_after == 90 && aws_dlm_lifecycle_policy.this.policy_details[0].schedule[0].retain_rule[0].interval == 5
    error_message = "both retentions follow their settings"
  }

  assert {
    condition     = aws_instance.this.tags.Name == "acme-orders-dev-build" && aws_backup_vault.this.name == "acme-orders-dev-build"
    error_message = "names follow the use's name"
  }
}

run "medium" {
  state_key = "medium"

  variables {
    size = "medium"
  }

  assert {
    condition     = aws_instance.this.instance_type == "m7i.large"
    error_message = "medium is m7i.large"
  }
}

run "long_name" {
  state_key = "long"

  variables {
    context = {
      boundary = {
        cloud    = "aws"
        id       = "acme-orders-and-invoices-production-europe-01"
        cloud_id = "222233334444"
        app      = "orders"
        env      = "dev"
        region   = "us-east-1"
      }
      naming     = { pattern = "acme-orders-and-invoices-production-europe-01-{resource}" }
      tags       = {}
      network    = { id = "vpc-0a1b2c3d4e5f60718", subnets = ["subnet-0a1b2c3d4e5f60718"] }
      guardrails = {}
    }
  }

  assert {
    condition     = length(aws_backup_vault.this.name) <= 50 && length(aws_backup_plan.this.name) <= 50 && length(aws_backup_selection.this.name) <= 50
    error_message = "AWS Backup takes names of at most 50 characters"
  }
}

run "no_subnet" {
  command   = plan
  state_key = "none"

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
      network    = { id = "vpc-0a1b2c3d4e5f60718", subnets = [] }
      guardrails = {}
    }
  }

  expect_failures = [var.context]
}

run "no_setup" {
  state_key = "no_setup"

  assert {
    condition     = aws_instance.this.user_data == null
    error_message = "without cloud_init the machine gets no user data"
  }
}

run "setup" {
  state_key = "setup"

  variables {
    cloud_init = "#cloud-config\npackages: [nginx]\n"
  }

  assert {
    condition     = aws_instance.this.user_data == "#cloud-config\npackages: [nginx]\n"
    error_message = "cloud_init is the machine's user data, as written"
  }
}

run "not_a_script" {
  command   = plan
  state_key = "refused"

  variables {
    cloud_init = "apt-get install nginx"
  }

  expect_failures = [var.cloud_init]
}
