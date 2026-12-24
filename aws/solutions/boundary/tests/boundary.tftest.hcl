mock_provider "aws" {
  source = "../../mocks"

  # Known at plan. The shared mocks give every bucket the same ID, which is not this bucket's.
  override_resource {
    target          = aws_s3_bucket.state
    override_during = plan
    values          = { id = "acme-orders-dev-tfstate" }
  }
}

variables {
  boundary = {
    id       = "acme-orders-dev"
    app      = "orders"
    env      = "dev"
    region   = "us-east-1"
    place    = "workloads/nonprod"
    cloud_id = "222233334444"
  }
  deploy_subject = "repo:acme@1234567/orders@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.1.0"
  guardrails = {
    allowed_regions    = ["us-east-1", "eu-west-1"]
    public_ip          = "denied"
    public_storage     = "denied"
    identity_keys      = "denied"
    encryption_at_rest = "required"
    audit_logs         = "central"
    required_tags      = ["app", "owner"]
  }
  log_destination = "arn:aws:s3:::acme-audit-logs"
  tags            = { app = "orders" }
  network         = null
  state_bucket    = "acme-orders-dev-tfstate"
}

# Every run only plans: the bucket is never destroyed, so an applied one could not be cleaned up.
run "trust" {
  command = plan

  assert {
    condition = jsondecode(aws_iam_role.deploy.assume_role_policy) == {
      Version = "2012-10-17"
      Statement = [{
        Effect    = "Allow"
        Principal = { Federated = "arn:aws:iam::222233334444:oidc-provider/token.actions.githubusercontent.com" }
        Action    = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
            "token.actions.githubusercontent.com:sub" = "repo:acme@1234567/orders@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.1.0"
          }
        }
      }]
    }
    error_message = "only the one subject may sign in, compared letter by letter, and nobody else is trusted"
  }

  assert {
    condition = (
      aws_iam_openid_connect_provider.github.url == "https://token.actions.githubusercontent.com" &&
      aws_iam_openid_connect_provider.github.client_id_list == toset(["sts.amazonaws.com"])
    )
    error_message = "tokens come from GitHub, for the audience sts.amazonaws.com alone"
  }
}

run "state" {
  command = plan

  assert {
    condition     = aws_s3_bucket.state.bucket == "acme-orders-dev-tfstate" && aws_s3_bucket.state.force_destroy == false
    error_message = "the bucket has the name it was given and is never emptied by Terraform"
  }

  assert {
    condition = (
      aws_s3_bucket_versioning.state.bucket == "acme-orders-dev-tfstate" &&
      aws_s3_bucket_versioning.state.versioning_configuration[0].status == "Enabled"
    )
    error_message = "the state bucket is versioned"
  }

  # A count of versions to keep would let many quick writes push the good ones out.
  assert {
    condition = (
      aws_s3_bucket_lifecycle_configuration.state.bucket == "acme-orders-dev-tfstate" &&
      length(aws_s3_bucket_lifecycle_configuration.state.rule) == 1 &&
      aws_s3_bucket_lifecycle_configuration.state.rule[0].status == "Enabled" &&
      aws_s3_bucket_lifecycle_configuration.state.rule[0].noncurrent_version_expiration[0].noncurrent_days == 90 &&
      aws_s3_bucket_lifecycle_configuration.state.rule[0].noncurrent_version_expiration[0].newer_noncurrent_versions == null &&
      length(aws_s3_bucket_lifecycle_configuration.state.rule[0].expiration) == 0 &&
      aws_s3_bucket_lifecycle_configuration.state.rule[0].abort_incomplete_multipart_upload[0].days_after_initiation == 7
    )
    error_message = "old versions stay 90 days however many there are, and current state never expires"
  }

  assert {
    condition = (
      aws_s3_bucket_server_side_encryption_configuration.state.bucket == "acme-orders-dev-tfstate" &&
      one(one(aws_s3_bucket_server_side_encryption_configuration.state.rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256"
    )
    error_message = "encrypted with S3's own keys: a team could delete a KMS key in its account"
  }

  assert {
    condition = (
      aws_s3_bucket_public_access_block.state.bucket == "acme-orders-dev-tfstate" &&
      aws_s3_bucket_public_access_block.state.block_public_acls &&
      aws_s3_bucket_public_access_block.state.block_public_policy &&
      aws_s3_bucket_public_access_block.state.ignore_public_acls &&
      aws_s3_bucket_public_access_block.state.restrict_public_buckets
    )
    error_message = "all public access to the state is blocked"
  }

  assert {
    condition = aws_s3_bucket_policy.state.bucket == "acme-orders-dev-tfstate" && jsondecode(aws_s3_bucket_policy.state.policy).Statement == [
      {
        Sid       = "DenyPlainHttp"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = ["arn:aws:s3:::acme-orders-dev-tfstate", "arn:aws:s3:::acme-orders-dev-tfstate/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
      {
        Sid       = "State"
        Effect    = "Deny"
        Principal = "*"
        NotAction = ["s3:Get*", "s3:List*", "s3:PutObject", "s3:DeleteObject"]
        Resource  = ["arn:aws:s3:::acme-orders-dev-tfstate", "arn:aws:s3:::acme-orders-dev-tfstate/*"]
        Condition = { ArnNotLike = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" } }
      },
    ]
    error_message = "the bucket itself refuses plain HTTP, and any change of its settings or old versions but by FactoryAdmin"
  }

  assert {
    condition     = local.state == { bucket = "acme-orders-dev-tfstate", prefix = "apps/", region = "us-east-1" }
    error_message = "the handoff points at this bucket"
  }
}

run "deploy" {
  command = plan

  assert {
    condition = (
      aws_iam_role.deploy.name == "factory-deploy" &&
      aws_iam_role.deploy.path == "/" &&
      aws_iam_role.deploy.permissions_boundary == "arn:aws:iam::222233334444:policy/factory-permissions-boundary" &&
      aws_iam_policy.boundary.name == "factory-permissions-boundary" &&
      aws_iam_policy.boundary.path == "/"
    )
    error_message = "the deploy role is factory-deploy, inside the permissions boundary, both under the names the guardrails protect"
  }

  assert {
    condition = (
      aws_iam_role_policy_attachment.deploy.role == "factory-deploy" &&
      aws_iam_role_policy_attachment.deploy.policy_arn == "arn:aws:iam::aws:policy/AdministratorAccess" &&
      aws_iam_role_policy.deploy.role == "factory-deploy"
    )
    error_message = "the deploy role is an administrator, less its own limits"
  }

  assert {
    condition     = local.deploy_identity == { deploy_as = "arn:aws:iam::222233334444:role/factory-deploy", auth = "oidc" }
    error_message = "the pipeline signs in as factory-deploy"
  }
}

run "limits" {
  command = plan

  assert {
    condition = jsondecode(aws_iam_policy.boundary.policy).Statement == concat(
      [{ Sid = "Allow", Effect = "Allow", Action = "*", Resource = "*" }],
      jsondecode(aws_iam_role_policy.deploy.policy).Statement,
    )
    error_message = "the permissions boundary allows everything, then denies what the deploy role is denied"
  }

  assert {
    condition = [for s in jsondecode(aws_iam_role_policy.deploy.policy).Statement : "${s.Effect} ${s.Sid}"] == [
      "Deny Factory", "Deny RoleLimits", "Deny RoleLimitsRemoval", "Deny State", "Deny Trail", "Deny Account",
      "Deny Network", "Deny Guardrails",
    ]
    error_message = "the deploy role's own policy only denies, and holds every limit"
  }

  # AWS allows 6144 characters, not counting white space. This keeps room for more.
  assert {
    condition = alltrue([
      for policy in [aws_iam_policy.boundary.policy, aws_iam_role_policy.deploy.policy] :
      length(replace(policy, "/\\s/", "")) < 5000
    ])
    error_message = "each policy must stay under 5000 characters"
  }

  # Each statement is compared whole: an action, resource or condition more or less would change
  # what it stops.
  assert {
    condition = [for s in jsondecode(aws_iam_policy.boundary.policy).Statement : s if s.Sid == "Factory"] == [{
      Sid       = "Factory"
      Effect    = "Deny"
      NotAction = ["iam:Generate*", "iam:Get*", "iam:List*", "iam:Simulate*"]
      Resource = [
        "arn:aws:iam::222233334444:role/FactoryAdmin",
        "arn:aws:iam::222233334444:role/factory-deploy",
        "arn:aws:iam::222233334444:policy/factory-permissions-boundary",
        "arn:aws:iam::222233334444:oidc-provider/token.actions.githubusercontent.com",
        "arn:aws:iam::222233334444:role/AWSCloudFormationStackSetExecutionRole",
        "arn:aws:iam::222233334444:role/AWSControlTowerExecution",
        "arn:aws:iam::222233334444:role/AWSAFTExecution",
        "arn:aws:iam::222233334444:role/AWSAFTService",
        "arn:aws:iam::222233334444:role/OrganizationAccountAccessRole",
        "arn:aws:iam::222233334444:role/company/*",
        "arn:aws:iam::222233334444:role/stacksets-exec-*",
      ]
    }]
    error_message = "the factory's roles, policy and sign-in, and the company's administrator roles, may only be read: not changed, assumed or passed"
  }

  # StringNotEquals also matches a request that names no boundary.
  assert {
    condition = [for s in jsondecode(aws_iam_policy.boundary.policy).Statement : s if s.Sid == "RoleLimits"] == [{
      Sid    = "RoleLimits"
      Effect = "Deny"
      Action = [
        "iam:AttachRolePolicy", "iam:AttachUserPolicy", "iam:CreateRole", "iam:CreateUser",
        "iam:PutRolePermissionsBoundary", "iam:PutRolePolicy", "iam:PutUserPermissionsBoundary", "iam:PutUserPolicy",
      ]
      Resource  = "*"
      Condition = { StringNotEquals = { "iam:PermissionsBoundary" = "arn:aws:iam::222233334444:policy/factory-permissions-boundary" } }
    }]
    error_message = "no role or user is made, or given rights, without this very permissions boundary"
  }

  assert {
    condition = [for s in jsondecode(aws_iam_policy.boundary.policy).Statement : s if s.Sid == "RoleLimitsRemoval"] == [{
      Sid      = "RoleLimitsRemoval"
      Effect   = "Deny"
      Action   = ["iam:DeleteRolePermissionsBoundary", "iam:DeleteUserPermissionsBoundary"]
      Resource = "*"
    }]
    error_message = "a permissions boundary never comes off"
  }

  assert {
    condition = [for s in jsondecode(aws_iam_policy.boundary.policy).Statement : s if s.Sid == "State"] == [{
      Sid       = "State"
      Effect    = "Deny"
      NotAction = ["s3:Get*", "s3:List*", "s3:PutObject", "s3:DeleteObject"]
      Resource  = ["arn:aws:s3:::acme-orders-dev-tfstate", "arn:aws:s3:::acme-orders-dev-tfstate/*"]
    }]
    error_message = "on the state bucket only reading, listing, PutObject and DeleteObject, never DeleteObjectVersion"
  }

  assert {
    condition = [for s in jsondecode(aws_iam_policy.boundary.policy).Statement : s if s.Sid == "Trail"] == [{
      Sid       = "Trail"
      Effect    = "Deny"
      NotAction = ["cloudtrail:Describe*", "cloudtrail:Get*", "cloudtrail:List*"]
      Resource  = "arn:aws:cloudtrail:*:222233334444:trail/factory-audit"
    }]
    error_message = "the trail may only be read"
  }

  assert {
    condition = [for s in jsondecode(aws_iam_policy.boundary.policy).Statement : s if s.Sid == "Account"] == [{
      Sid    = "Account"
      Effect = "Deny"
      Action = [
        "account:Accept*", "account:Close*", "account:Delete*", "account:Disable*", "account:Enable*", "account:Put*",
        "account:Start*", "organizations:Accept*", "organizations:Leave*",
      ]
      Resource = "*"
    }]
    error_message = "the account stays in the organization, open, and with its own contacts and regions"
  }

  assert {
    condition = [for s in jsondecode(aws_iam_policy.boundary.policy).Statement : s if s.Sid == "Network"] == [{
      Sid    = "Network"
      Effect = "Deny"
      Action = [
        "ec2:AcceptTransitGateway*", "ec2:AcceptVpcPeering*",
        "ec2:Associate*Gateway*", "ec2:AssociateDhcpOptions", "ec2:AssociateRoute*", "ec2:AssociateSubnet*", "ec2:AssociateVpc*",
        "ec2:Attach*Gateway",
        "ec2:Create*Gateway*", "ec2:Create*NetworkAcl*", "ec2:Create*Route*", "ec2:Create*Subnet*", "ec2:Create*Vpc",
        "ec2:Create*VpcBlock*", "ec2:Create*VpcEncryption*", "ec2:Create*VpcPeering*", "ec2:Create*Vpn*",
        "ec2:Delete*Gateway*", "ec2:Delete*NetworkAcl*", "ec2:Delete*Route*", "ec2:Delete*Subnet*", "ec2:Delete*Vpc",
        "ec2:Delete*VpcBlock*", "ec2:Delete*VpcEncryption*", "ec2:Delete*VpcPeering*", "ec2:Delete*Vpn*",
        "ec2:Detach*Gateway",
        "ec2:Disable*Route*", "ec2:Disassociate*Gateway*", "ec2:DisassociateRoute*", "ec2:DisassociateSubnet*", "ec2:DisassociateVpc*",
        "ec2:Enable*Route*",
        "ec2:Modify*Gateway*", "ec2:Modify*Route*", "ec2:Modify*Subnet*", "ec2:Modify*Vpn*", "ec2:ModifyVpcAttribute",
        "ec2:ModifyVpcBlock*", "ec2:Modify*VpcEncryption*", "ec2:ModifyVpcPeering*", "ec2:ModifyVpcTenancy",
        "ec2:RejectVpcPeering*", "ec2:Replace*Route*", "ec2:ReplaceNetworkAcl*",
        "networkmanager:AcceptAttachment", "networkmanager:Create*Attachment", "networkmanager:Create*Peering",
        "networkmanager:UpdateVpcAttachment",
        "vpc-lattice:CreateResourceGateway", "vpc-lattice:CreateServiceNetworkVpc*", "vpc-lattice:UpdateServiceNetworkVpc*",
      ]
      Resource = "*"
    }]
    error_message = "no VPC, subnet, route, gateway, peering or network ACL is made or changed"
  }

  assert {
    condition = [for s in jsondecode(aws_iam_policy.boundary.policy).Statement : s if s.Sid == "Guardrails"] == [{
      Sid    = "Guardrails"
      Effect = "Deny"
      Action = [
        "ec2:DisableEbsEncryptionByDefault",
        "ec2:DisableImageBlockPublicAccess", "ec2:DisableSnapshotBlockPublicAccess", "ec2:EnableSnapshotBlockPublicAccess",
      ]
      Resource = "*"
    }]
    error_message = "the settings made here for the guardrails cannot be loosened"
  }
}

# af-south-1 is allowed but has to be switched on first; the others are on in every account.
run "settings" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["us-east-1", "af-south-1"], public_ip = "denied", public_storage = "denied", identity_keys = "denied"
      encryption_at_rest = "required", audit_logs = "central", required_tags = []
    }
  }

  assert {
    condition = local.regions == toset([
      "ap-northeast-1", "ap-northeast-2", "ap-northeast-3", "ap-south-1", "ap-southeast-1", "ap-southeast-2",
      "ca-central-1", "eu-central-1", "eu-north-1", "eu-west-1", "eu-west-2", "eu-west-3", "sa-east-1",
      "us-east-1", "us-east-2", "us-west-1", "us-west-2", "af-south-1",
    ])
    error_message = "every region that is on by default, allowed or not, and every other allowed one"
  }

  assert {
    condition = (
      { for r in aws_vpc_block_public_access_options.this : r.region => r.internet_gateway_block_mode } ==
      { for region in local.regions : region => "block-bidirectional" }
    )
    error_message = "no traffic to or from an internet gateway, in every region"
  }

  assert {
    condition = (
      { for r in aws_ebs_encryption_by_default.this : r.region => r.enabled } ==
      { for region in local.regions : region => true }
    )
    error_message = "volumes are encrypted by default in every region"
  }

  assert {
    condition = (
      { for r in aws_ebs_snapshot_block_public_access.this : r.region => r.state } ==
      { for region in local.regions : region => "block-all-sharing" }
    )
    error_message = "no snapshot is public in any region, also one made public before"
  }

  assert {
    condition = (
      { for r in aws_ec2_image_block_public_access.this : r.region => r.state } ==
      { for region in local.regions : region => "block-new-sharing" }
    )
    error_message = "no machine image can be made public in any region"
  }
}

# What was last applied in full is not what the module would apply now.
run "stale" {
  command = plan

  override_resource {
    target          = terraform_data.applied
    override_during = plan
    values          = { output = "the hash of earlier settings" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "after a run that did not finish, the boundary must not be handed on"
  }
}

run "never_finished" {
  command = plan

  override_resource {
    target          = terraform_data.applied
    override_during = plan
    values          = { output = null }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "before a first run has finished, the boundary must not be handed on"
  }
}

run "public_ip_exception" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["us-east-1"], public_ip = "allowed", public_storage = "denied", identity_keys = "denied"
      encryption_at_rest = "required", audit_logs = "central", required_tags = []
    }
  }

  assert {
    condition = (
      length(aws_vpc_block_public_access_options.this) == 0 && length(aws_ebs_encryption_by_default.this) == 17 &&
      length(aws_ebs_snapshot_block_public_access.this) == 17 && length(aws_ec2_image_block_public_access.this) == 17
    )
    error_message = "an exception for public_ip lifts VPC Block Public Access and nothing else"
  }
}

run "public_storage_exception" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["us-east-1"], public_ip = "denied", public_storage = "allowed", identity_keys = "denied"
      encryption_at_rest = "required", audit_logs = "central", required_tags = []
    }
  }

  assert {
    condition = (
      length(aws_ebs_snapshot_block_public_access.this) == 0 && length(aws_ec2_image_block_public_access.this) == 0 &&
      length(aws_vpc_block_public_access_options.this) == 17 && length(aws_ebs_encryption_by_default.this) == 17
    )
    error_message = "an exception for public_storage lifts the sharing blocks and nothing else"
  }

  # Terraform leaves the block on images on when it forgets it, so the team must be able to lift it.
  assert {
    condition = [for s in jsondecode(aws_iam_policy.boundary.policy).Statement : s.Action if s.Sid == "Guardrails"] == [
      ["ec2:DisableEbsEncryptionByDefault"]
    ]
    error_message = "the team may then change the sharing blocks"
  }

  # The state never becomes public with it.
  assert {
    condition     = aws_s3_bucket_public_access_block.state.block_public_policy && aws_s3_bucket_public_access_block.state.restrict_public_buckets
    error_message = "the state stays private"
  }
}

run "encryption_exception" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["us-east-1"], public_ip = "denied", public_storage = "allowed", identity_keys = "denied"
      encryption_at_rest = "optional", audit_logs = "central", required_tags = []
    }
  }

  assert {
    condition     = length(aws_ebs_encryption_by_default.this) == 0 && length(aws_vpc_block_public_access_options.this) == 17
    error_message = "an exception for encryption_at_rest lifts default encryption and nothing else"
  }

  # A statement without actions would be refused by AWS.
  assert {
    condition     = [for s in jsondecode(aws_iam_policy.boundary.policy).Statement : s.Sid if s.Sid == "Guardrails"] == []
    error_message = "with nothing left to protect, the statement is gone"
  }
}

run "central" {
  command = plan

  assert {
    condition = (
      aws_cloudtrail.audit[0].name == "factory-audit" &&
      aws_cloudtrail.audit[0].s3_bucket_name == "acme-audit-logs" &&
      aws_cloudtrail.audit[0].s3_key_prefix == null &&
      aws_cloudtrail.audit[0].is_multi_region_trail &&
      aws_cloudtrail.audit[0].include_global_service_events &&
      aws_cloudtrail.audit[0].enable_log_file_validation &&
      aws_cloudtrail.audit[0].enable_logging
    )
    error_message = "one running trail for all regions and global services, with validated files, into the company's bucket"
  }
}

run "central_with_prefix" {
  command = plan

  variables {
    log_destination = "arn:aws:s3:::acme-audit-logs/factory/accounts"
  }

  assert {
    condition = (
      aws_cloudtrail.audit[0].s3_bucket_name == "acme-audit-logs" &&
      aws_cloudtrail.audit[0].s3_key_prefix == "factory/accounts"
    )
    error_message = "what follows the bucket name in the ARN is the prefix"
  }
}

run "local" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["us-east-1"], public_ip = "denied", public_storage = "denied", identity_keys = "denied"
      encryption_at_rest = "required", audit_logs = "local", required_tags = []
    }
    log_destination = null
  }

  assert {
    condition     = length(aws_cloudtrail.audit) == 0
    error_message = "without a destination there is no trail"
  }
}

run "refuses_central_without_destination" {
  command = plan

  variables {
    log_destination = null
  }

  expect_failures = [var.log_destination]
}

run "refuses_other_destination" {
  command = plan

  variables {
    log_destination = "arn:aws:logs:us-east-1:111122223333:log-group:audit"
  }

  expect_failures = [var.log_destination]
}

run "refuses_wildcard_subject" {
  command = plan

  variables {
    deploy_subject = "repo:acme/orders:*"
  }

  expect_failures = [var.deploy_subject]
}

run "refuses_policy_variable_in_subject" {
  command = plan

  variables {
    deploy_subject = "repo:$${token.actions.githubusercontent.com:repository}"
  }

  expect_failures = [var.deploy_subject]
}

run "refuses_misspelled_guardrail" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["us-east-1"], public_ip = "Denied", public_storage = "denied", identity_keys = "denied"
      encryption_at_rest = "required", audit_logs = "central", required_tags = []
    }
  }

  expect_failures = [var.guardrails]
}

run "refuses_account_id" {
  command = plan

  variables {
    boundary = {
      id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east-1", place = "workloads/nonprod", cloud_id = "*"
    }
  }

  expect_failures = [var.boundary]
}

run "refuses_bucket_name" {
  command = plan

  variables {
    state_bucket = "acme-*"
  }

  expect_failures = [var.state_bucket]
}
