mock_provider "aws" {
  source = "../../mocks"

  # Known at plan, because the policies are written from the account's ID. 222233334444 is the new
  # account; the provider itself is signed in to 111122223333.
  override_resource {
    target          = aws_organizations_account.this
    override_during = plan
    values          = { id = "222233334444" }
  }
  override_resource {
    target          = aws_organizations_policy.guardrails
    override_during = plan
    values          = { id = "p-guardrails" }
  }
  override_resource {
    target          = aws_organizations_policy.public_storage
    override_during = plan
    values          = { id = "p-storage1" }
  }
  override_resource {
    target          = aws_organizations_policy_attachment.guardrails
    override_during = plan
    values          = { id = "222233334444:p-guardrails" }
  }
  override_resource {
    target          = aws_organizations_policy_attachment.public_storage
    override_during = plan
    values          = { id = "222233334444:p-storage1" }
  }
}

variables {
  boundary = {
    id          = "acme-orders-dev"
    app         = "orders"
    env         = "dev"
    region      = "us-east-1"
    place       = "workloads/nonprod"
    place_id    = "ou-ab12-22222222"
    existing_id = null
    email       = "aws+acme-orders-dev@acme.example"
  }
  access = [
    { group_id = "906790d2-0000-0000-0000-000000000001", role = "auditor" },
    { group_id = "906790d2-0000-0000-0000-000000000002", role = "reader" },
  ]
  org = { root_id = "r-ab12", billing_id = "111122223333" }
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
}

# Every run only plans: the account is never destroyed, so an applied one could not be cleaned up.
run "account" {
  command = plan

  assert {
    condition = (
      aws_organizations_account.this.name == "acme-orders-dev" &&
      aws_organizations_account.this.email == "aws+acme-orders-dev@acme.example" &&
      aws_organizations_account.this.parent_id == "ou-ab12-22222222" &&
      aws_organizations_account.this.role_name == "FactoryAdmin" &&
      aws_organizations_account.this.close_on_deletion == false
    )
    error_message = "the account is named by the boundary, placed at place_id, has the role FactoryAdmin and is never closed"
  }

  assert {
    condition     = output.cloud_id == "222233334444" && output.admin_role == "arn:aws:iam::222233334444:role/FactoryAdmin"
    error_message = "the outputs must name the new account, not the management account"
  }
}

run "default" {
  command = plan

  variables {
    guardrails = {
      allowed_regions = [
        "us-east-1", "us-east-2", "us-west-1", "us-west-2", "ca-central-1", "ca-west-1", "sa-east-1",
        "eu-west-1", "eu-west-2", "eu-west-3", "eu-central-1", "eu-central-2", "eu-north-1",
        "eu-south-1", "eu-south-2", "ap-south-1", "ap-southeast-1", "ap-southeast-2",
        "ap-northeast-1", "ap-northeast-2",
      ]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app", "owner"]
    }
  }

  assert {
    condition = (
      aws_organizations_policy.guardrails.name == "factory-acme-orders-dev" &&
      aws_organizations_policy.guardrails.type == "SERVICE_CONTROL_POLICY" &&
      aws_organizations_policy_attachment.guardrails.policy_id == "p-guardrails" &&
      aws_organizations_policy_attachment.guardrails.target_id == "222233334444"
    )
    error_message = "one service control policy, attached to the new account"
  }

  assert {
    condition     = aws_organizations_policy.guardrails.skip_destroy && aws_organizations_policy_attachment.guardrails.skip_destroy
    error_message = "Terraform must never delete the policy or take it off the account"
  }

  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s.Sid] == [
      "Regions", "Factory", "FactoryRoles",
      "PublicIp", "PublicIpInterface", "PublicIpDefault", "PublicIpCluster", "PublicIpDatabase", "PublicIpTask",
      "Keys",
      "Encryption", "EncryptionDatabase", "EncryptionCluster", "EncryptionDefault",
      "Trail",
    ]
    error_message = "the policy must hold the statements of all six groups"
  }

  # The older limit of AWS. Today's is 10240.
  assert {
    condition     = length(aws_organizations_policy.guardrails.content) < 5120
    error_message = "with 20 regions the policy must stay under 5120 characters: ${length(aws_organizations_policy.guardrails.content)}"
  }

  assert {
    condition = output.enforced_by == {
      allowed_regions    = "cloud"
      public_ip          = "cloud"
      public_storage     = "cloud"
      identity_keys      = "cloud"
      encryption_at_rest = "cloud"
      audit_logs         = "cloud"
      required_tags      = "pipeline"
    }
    error_message = "every guardrail but required_tags is enforced by the cloud"
  }
}

run "exempt" {
  command = plan

  assert {
    condition = alltrue([
      for s in jsondecode(aws_organizations_policy.guardrails.content).Statement :
      s.Effect == "Deny" && s.Condition.ArnNotLike == { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
    ])
    error_message = "every statement denies, and exempts FactoryAdmin of this account and no one else"
  }
}

run "regions" {
  command = plan

  assert {
    condition = alltrue([
      for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : (
        s.Resource == "*" && s.Condition.StringNotEquals == { "aws:RequestedRegion" = ["us-east-1", "eu-west-1"] } &&
        length(setsubtract(["iam:*", "sts:*", "organizations:*", "route53:*", "cloudfront:*", "support:*", "health:*", "budgets:*", "ce:*", "cur:*"], s.NotAction)) == 0 &&
        length(setintersection(["*", "ec2:*", "s3:*", "kms:*", "rds:*", "acm:*"], s.NotAction)) == 0
      ) if s.Sid == "Regions"
    ])
    error_message = "everything but the global services is denied outside allowed_regions"
  }
}

run "factory" {
  command = plan

  assert {
    condition = alltrue([
      for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : (
        toset(s.Action) == toset(["organizations:LeaveOrganization", "organizations:AcceptHandshake", "account:CloseAccount"]) &&
        s.Resource == "*" && keys(s.Condition) == ["ArnNotLike"]
      ) if s.Sid == "Factory"
    ])
    error_message = "the account may not leave the organization or be closed from inside"
  }

  # Only reads, and the sign-in of the pipeline, are left out of the deny.
  assert {
    condition = alltrue([
      for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : (
        toset(s.NotAction) == toset(["iam:Generate*", "iam:Get*", "iam:List*", "iam:Simulate*", "sts:AssumeRoleWithWebIdentity", "sts:TagSession"]) &&
        toset(s.Resource) == toset([
          "arn:aws:iam::222233334444:role/FactoryAdmin",
          "arn:aws:iam::222233334444:role/factory-deploy",
          "arn:aws:iam::222233334444:policy/factory-permissions-boundary",
          "arn:aws:iam::222233334444:oidc-provider/token.actions.githubusercontent.com",
        ]) && keys(s.Condition) == ["ArnNotLike"]
      ) if s.Sid == "FactoryRoles"
    ])
    error_message = "the factory's own roles, policy and sign-in may only be read"
  }
}

run "public_ip" {
  command = plan

  assert {
    condition = alltrue([
      for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : (
        length(setsubtract(["ec2:AllocateAddress", "ec2:AssociateAddress", "ec2:AcceptAddressTransfer", "lambda:CreateFunctionUrlConfig", "cloudfront:CreateDistribution*"], s.Action)) == 0 &&
        s.Resource == "*" && keys(s.Condition) == ["ArnNotLike"]
      ) if s.Sid == "PublicIp"
    ])
    error_message = "no elastic IP, function URL or public distribution may be made"
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : (
        contains(s.Action, "ec2:RunInstances") && s.Condition.Bool == { "ec2:AssociatePublicIpAddress" = "true" } &&
        s.Resource == "*"
      ) if s.Sid == "PublicIpInterface"
    ])
    error_message = "no instance may start with a public address"
  }

  # Both are public when the request does not say. StringNotEquals and ...IfExists match a request
  # without the key; StringEquals internet-facing or a plain Bool would let it through.
  assert {
    condition = alltrue([
      for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : (
        toset(s.Action) == toset(["elasticloadbalancing:CreateLoadBalancer", "eks:CreateCluster"]) &&
        s.Condition == {
          ArnNotLike      = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
          StringNotEquals = { "elasticloadbalancing:Scheme" = "internal" }
          BoolIfExists    = { "eks:endpointPublicAccess" = "true" }
        }
      ) if s.Sid == "PublicIpDefault"
    ])
    error_message = "only an internal load balancer and a cluster with a private endpoint may be made"
  }

  # A plain Bool: any other change to a cluster must go through.
  assert {
    condition = alltrue([
      for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : (
        s.Action == "eks:UpdateClusterConfig" && s.Condition.Bool == { "eks:endpointPublicAccess" = "true" } &&
        toset(keys(s.Condition)) == toset(["ArnNotLike", "Bool"])
      ) if s.Sid == "PublicIpCluster"
    ])
    error_message = "a cluster's endpoint may not be made public later"
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : (
        s.Sid == "PublicIpDatabase" ? contains(s.Action, "rds:Create*") && s.Condition.Bool == { "rds:PubliclyAccessible" = "true" } :
        contains(s.Action, "ecs:Create*") && s.Condition.Bool == { "ecs:auto-assign-public-ip" = "true" }
      ) if contains(["PublicIpDatabase", "PublicIpTask"], s.Sid)
    ])
    error_message = "no public database and no public container task"
  }
}

run "encryption" {
  command = plan

  # On every resource, an encrypted volume from an unencrypted snapshot would be denied too.
  assert {
    condition = alltrue([
      for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : (
        length(setsubtract(["ec2:CreateVolume", "ec2:RunInstances"], s.Action)) == 0 &&
        s.Resource == "arn:aws:ec2:*:*:volume/*" && s.Condition.Bool == { "ec2:Encrypted" = "false" }
      ) if s.Sid == "Encryption"
    ])
    error_message = "unencrypted volumes are denied"
  }

  # An Aurora instance says it is unencrypted whatever its cluster is, so only its cluster counts.
  assert {
    condition = alltrue([
      for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : (
        s.Action == "rds:CreateDBInstance" && s.Resource == "arn:aws:rds:*:*:db:*" &&
        s.Condition.BoolIfExists == { "rds:StorageEncrypted" = "false" } &&
        s.Condition.StringNotLike == { "rds:DatabaseEngine" = ["aurora*", "docdb*", "neptune*"] }
      ) if s.Sid == "EncryptionDatabase"
    ])
    error_message = "unencrypted database instances are denied, except in a cluster"
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : (
        s.Action == "rds:CreateDBCluster" && s.Resource == "arn:aws:rds:*:*:cluster:*" &&
        s.Condition.BoolIfExists == { "rds:StorageEncrypted" = "false" } &&
        toset(keys(s.Condition)) == toset(["ArnNotLike", "BoolIfExists"])
      ) if s.Sid == "EncryptionCluster"
    ])
    error_message = "unencrypted database clusters are denied, Aurora included"
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : (
        toset(s.Action) == toset(["ec2:DisableEbsEncryptionByDefault", "elasticfilesystem:CreateFileSystem"]) &&
        s.Resource == "*" && s.Condition.BoolIfExists == { "elasticfilesystem:Encrypted" = "false" }
      ) if s.Sid == "EncryptionDefault"
    ])
    error_message = "unencrypted file systems are denied, also when the request does not say, and default volume encryption stays on"
  }
}

run "keys_and_trail" {
  command = plan

  assert {
    condition = alltrue([
      for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : (
        length(setsubtract(["iam:CreateUser", "iam:CreateAccessKey"], s.Action)) == 0 && s.Resource == "*" && keys(s.Condition) == ["ArnNotLike"]
      ) if s.Sid == "Keys"
    ])
    error_message = "no user and no access key may be created"
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : (
        length(setsubtract(["cloudtrail:StopLogging", "cloudtrail:DeleteTrail", "cloudtrail:UpdateTrail", "cloudtrail:Put*"], s.Action)) == 0 &&
        s.Resource == "arn:aws:cloudtrail:*:222233334444:trail/factory-audit" && keys(s.Condition) == ["ArnNotLike"]
      ) if s.Sid == "Trail"
    ])
    error_message = "the trail factory-audit may not be stopped, changed or deleted, in any region"
  }
}

run "public_storage" {
  command = plan

  assert {
    condition = (
      aws_organizations_policy.public_storage[0].type == "S3_POLICY" &&
      jsondecode(aws_organizations_policy.public_storage[0].content) == {
        s3_attributes = { public_access_block_configuration = { "@@assign" = "all" } }
      } &&
      aws_organizations_policy_attachment.public_storage[0].policy_id == "p-storage1" &&
      aws_organizations_policy_attachment.public_storage[0].target_id == "222233334444"
    )
    error_message = "an S3 policy that blocks all public access, attached to the new account"
  }
  assert {
    condition     = aws_organizations_policy.public_storage[0].name != aws_organizations_policy.guardrails.name
    error_message = "the two policies need different names"
  }
}

run "exception" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["us-east-1"]
      public_ip          = "allowed"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = []
    }
  }

  assert {
    condition = (
      !anytrue([for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : startswith(s.Sid, "PublicIp")]) &&
      length([for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if contains(["Regions", "Factory", "FactoryRoles", "Keys", "Encryption", "Trail"], s.Sid)]) == 6
    )
    error_message = "an exception for public_ip lifts the PublicIp statements and nothing else"
  }
  assert {
    condition     = output.enforced_by.public_ip == "pipeline" && output.enforced_by.identity_keys == "cloud"
    error_message = "a value that restricts nothing is not enforced by the cloud"
  }
}

# Every guardrail that can be lifted is. What protects the factory itself stays.
run "all_lifted" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["eu-west-1"]
      public_ip          = "allowed"
      public_storage     = "allowed"
      identity_keys      = "allowed"
      encryption_at_rest = "optional"
      audit_logs         = "local"
      required_tags      = []
    }
    log_destination = null
  }

  assert {
    condition     = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s.Sid] == ["Regions", "Factory", "FactoryRoles"]
    error_message = "only the regions and the factory's own protection are left"
  }
  assert {
    condition     = length(aws_organizations_policy.public_storage) == 0 && length(aws_organizations_policy_attachment.public_storage) == 0
    error_message = "public_storage = allowed applies no S3 policy"
  }
  assert {
    condition     = toset([for name, by in output.enforced_by : name if by == "cloud"]) == toset(["allowed_regions"])
    error_message = "only allowed_regions is still enforced by the cloud"
  }
}

# A failed apply still writes the outputs it can work out. An attachment without an ID stands for
# one that was not made.
run "scp_not_attached" {
  command = plan

  override_resource {
    target          = aws_organizations_policy_attachment.guardrails
    override_during = plan
    values          = { id = "" }
  }

  assert {
    condition     = output.cloud_id == null && output.admin_role == null && output.enforced_by == null
    error_message = "without its guardrails the account is not handed on"
  }
}

run "storage_policy_not_attached" {
  command = plan

  override_resource {
    target          = aws_organizations_policy_attachment.public_storage
    override_during = plan
    values          = { id = "" }
  }

  assert {
    condition     = output.cloud_id == null && output.admin_role == null && output.enforced_by == null
    error_message = "without its S3 policy the account is not handed on"
  }
}

run "access" {
  command = plan

  # The mock gives every permission set the same ARN.
  override_resource {
    target          = aws_ssoadmin_permission_set.this["reader"]
    override_during = plan
    values          = { arn = "arn:aws:sso:::permissionSet/ssoins-0a1b2c3d4e5f6071/ps-reader0000000000" }
  }
  override_resource {
    target          = aws_ssoadmin_permission_set.this["auditor"]
    override_during = plan
    values          = { arn = "arn:aws:sso:::permissionSet/ssoins-0a1b2c3d4e5f6071/ps-auditor000000000" }
  }

  assert {
    condition = { for role, set in aws_ssoadmin_permission_set.this : role => set.name } == {
      auditor = "auditor-${substr(sha256("acme-orders-dev"), 0, 6)}"
      reader  = "reader-${substr(sha256("acme-orders-dev"), 0, 6)}"
    }
    error_message = "one permission set for each role, named by role and boundary"
  }
  assert {
    condition     = { for role, a in aws_ssoadmin_managed_policy_attachment.this : role => a.managed_policy_arn } == { auditor = "arn:aws:iam::aws:policy/SecurityAudit", reader = "arn:aws:iam::aws:policy/ReadOnlyAccess" }
    error_message = "a reader gets ReadOnlyAccess and an auditor SecurityAudit"
  }
  assert {
    condition = (
      endswith(aws_ssoadmin_managed_policy_attachment.this["reader"].permission_set_arn, "ps-reader0000000000") &&
      endswith(aws_ssoadmin_managed_policy_attachment.this["auditor"].permission_set_arn, "ps-auditor000000000")
    )
    error_message = "each policy belongs to the permission set of its own role"
  }
  assert {
    condition = toset([
      for a in aws_ssoadmin_account_assignment.this : "${a.principal_id} ${reverse(split("/", a.permission_set_arn))[0]}"
      ]) == toset([
      "906790d2-0000-0000-0000-000000000001 ps-auditor000000000",
      "906790d2-0000-0000-0000-000000000002 ps-reader0000000000",
    ])
    error_message = "each group gets the permission set of its own role"
  }
  assert {
    condition = alltrue([
      for a in aws_ssoadmin_account_assignment.this :
      a.principal_type == "GROUP" && a.target_type == "AWS_ACCOUNT" && a.target_id == "222233334444" &&
      a.instance_arn == "arn:aws:sso:::instance/ssoins-0a1b2c3d4e5f6071"
    ])
    error_message = "groups are assigned to the new account, in the organization's Identity Center"
  }
}

# Two groups with one role share its permission set, and a group may have two roles.
run "shared_role" {
  command = plan

  variables {
    access = [
      { group_id = "906790d2-0000-0000-0000-000000000001", role = "billing_reader" },
      { group_id = "906790d2-0000-0000-0000-000000000001", role = "reader" },
      { group_id = "906790d2-0000-0000-0000-000000000002", role = "reader" },
    ]
  }

  assert {
    condition     = length(aws_ssoadmin_permission_set.this) == 2 && length(aws_ssoadmin_account_assignment.this) == 3
    error_message = "two roles make two permission sets, and three grants three assignments"
  }
  assert {
    condition = (
      aws_ssoadmin_managed_policy_attachment.this["billing_reader"].managed_policy_arn == "arn:aws:iam::aws:policy/AWSBillingReadOnlyAccess" &&
      alltrue([for set in aws_ssoadmin_permission_set.this : length(set.name) <= 32])
    )
    error_message = "billing_reader gets AWSBillingReadOnlyAccess, and names are at most 32 characters"
  }
}

run "no_identity_center" {
  command = plan

  override_data {
    target = data.aws_ssoadmin_instances.this
    values = { arns = [], identity_store_ids = [] }
  }

  expect_failures = [data.aws_ssoadmin_instances.this]
}

run "tags" {
  command = plan

  assert {
    condition     = output.enforced_by.required_tags == "pipeline"
    error_message = "nothing in AWS requires the tags"
  }
}

run "bad_role" {
  command = plan

  variables {
    access = [{ group_id = "906790d2-0000-0000-0000-000000000001", role = "admin" }]
  }
  expect_failures = [var.access]
}

run "bad_guardrail" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["us-east-1"]
      public_ip          = "Denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = []
    }
  }
  expect_failures = [var.guardrails]
}

run "no_region" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = []
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = []
    }
  }
  expect_failures = [var.guardrails]
}

# `us-*` would allow nothing: the regions are compared as they stand.
run "region_pattern" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["us-*"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = []
    }
  }
  expect_failures = [var.guardrails]
}

run "no_email" {
  command = plan

  variables {
    boundary = {
      id          = "acme-orders-dev"
      app         = "orders"
      env         = "dev"
      region      = "us-east-1"
      place       = "workloads/nonprod"
      place_id    = "ou-ab12-22222222"
      existing_id = null
      email       = null
    }
  }
  expect_failures = [var.boundary]
}
