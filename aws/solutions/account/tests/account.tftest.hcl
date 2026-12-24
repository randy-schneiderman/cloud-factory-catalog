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
      "Regions", "RegionsKey", "RegionsSecret", "Factory", "FactoryRoles",
      "PublicIp", "PublicIpInterface", "PublicIpDefault", "PublicIpCluster", "PublicIpDatabase", "PublicIpTask",
      "PublicIpApi", "PublicIpRestApi", "PublicIpRestApiChange",
      "Keys",
      "Encryption", "EncryptionDatabase", "EncryptionCluster", "EncryptionDefault",
      "Trail",
    ]
    error_message = "the policy must hold the statements of all six groups"
  }

  # AWS allows 10240. This leaves room for more regions and statements.
  assert {
    condition     = length(aws_organizations_policy.guardrails.content) < 8000
    error_message = "with 20 regions the policy must stay under 8000 characters: ${length(aws_organizations_policy.guardrails.content)}"
  }

  assert {
    condition = local.enforced == {
      allowed_regions    = true
      public_ip          = true
      public_storage     = true
      identity_keys      = true
      encryption_at_rest = true
      audit_logs         = true
      required_tags      = false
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

# Each statement is compared whole: an action, resource or condition more or less would change what
# it stops.
run "regions" {
  command = plan

  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "Regions"] == [{
      Sid    = "Regions"
      Effect = "Deny"
      NotAction = [
        "account:*", "artifact:*", "aws-marketplace:*", "billing:*", "budgets:*", "ce:*", "cloudfront:*", "cur:*",
        "ec2:DescribeRegions", "freetier:*", "globalaccelerator:*", "health:*", "iam:*", "organizations:*",
        "pricing:*", "route53:*", "route53domains:*", "s3:GetAccountPublic*", "s3:GetBucketLocation",
        "s3:ListAllMyBuckets", "shield:*", "sts:*", "support:*", "trustedadvisor:*", "wafv2:*",
      ]
      Resource = "*"
      Condition = {
        ArnNotLike      = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
        StringNotEquals = { "aws:RequestedRegion" = ["us-east-1", "eu-west-1"] }
      }
    }]
    error_message = "everything but exactly these global services is denied outside allowed_regions"
  }

  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "RegionsKey"] == [{
      Sid      = "RegionsKey"
      Effect   = "Deny"
      Action   = "kms:ReplicateKey"
      Resource = "*"
      Condition = {
        ArnNotLike      = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
        StringNotEquals = { "kms:ReplicaRegion" = ["us-east-1", "eu-west-1"] }
      }
    }]
    error_message = "a key may not be copied to a region that is not allowed"
  }

  # ForAnyValue does not match a request that names no region.
  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "RegionsSecret"] == [{
      Sid      = "RegionsSecret"
      Effect   = "Deny"
      Action   = ["secretsmanager:CreateSecret", "secretsmanager:ReplicateSecretToRegions"]
      Resource = "*"
      Condition = {
        ArnNotLike                    = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
        "ForAnyValue:StringNotEquals" = { "secretsmanager:AddReplicaRegions" = ["us-east-1", "eu-west-1"] }
      }
    }]
    error_message = "a secret may not be copied to a region that is not allowed, and one without copies may be made"
  }
}

run "factory" {
  command = plan

  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "Factory"] == [{
      Sid    = "Factory"
      Effect = "Deny"
      Action = [
        "organizations:LeaveOrganization", "organizations:AcceptHandshake", "account:CloseAccount",
        "account:EnableRegion", "account:DisableRegion",
      ]
      Resource = "*"
      Condition = {
        ArnNotLike = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
      }
    }]
    error_message = "the account may not leave the organization, be closed or change its regions from inside"
  }

  # Only reads, and the sign-in of the pipeline, are left out of the deny.
  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "FactoryRoles"] == [{
      Sid    = "FactoryRoles"
      Effect = "Deny"
      NotAction = [
        "iam:Generate*", "iam:Get*", "iam:List*", "iam:Simulate*", "sts:AssumeRoleWithWebIdentity", "sts:TagSession",
      ]
      Resource = [
        "arn:aws:iam::222233334444:role/FactoryAdmin",
        "arn:aws:iam::222233334444:role/factory-deploy",
        "arn:aws:iam::222233334444:policy/factory-permissions-boundary",
        "arn:aws:iam::222233334444:oidc-provider/token.actions.githubusercontent.com",
      ]
      Condition = {
        ArnNotLike = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
      }
    }]
    error_message = "the factory's own roles, policy and sign-in may only be read"
  }
}

run "public_ip" {
  command = plan

  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "PublicIp"] == [{
      Sid    = "PublicIp"
      Effect = "Deny"
      Action = [
        "ec2:AcceptAddressTransfer", "ec2:AllocateAddress", "ec2:AssociateAddress", "ec2:AttachInternetGateway",
        "ec2:CreateDefaultVpc", "ec2:CreateNatGateway", "ec2:CreateVpcBlockPublicAccessExclusion",
        "ec2:ModifyVpcBlockPublicAccessExclusion", "ec2:ModifyVpcBlockPublicAccessOptions",
        "cloudfront:CreateDistribution*", "globalaccelerator:Create*", "lambda:CreateFunctionUrlConfig", "lightsail:Create*",
      ]
      Resource = "*"
      Condition = {
        ArnNotLike = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
      }
    }]
    error_message = "no Elastic IP, nothing that is always public, and no change to VPC Block Public Access"
  }

  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "PublicIpInterface"] == [{
      Sid      = "PublicIpInterface"
      Effect   = "Deny"
      Action   = ["ec2:RunInstances", "ec2:ModifyNetworkInterfaceAttribute"]
      Resource = "*"
      Condition = {
        ArnNotLike = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
        Bool       = { "ec2:AssociatePublicIpAddress" = "true" }
      }
    }]
    error_message = "no instance may ask for a public address"
  }

  # Both are public when the request does not say. StringNotEquals and ...IfExists match a request
  # without the key; StringEquals internet-facing or a plain Bool would let it through.
  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "PublicIpDefault"] == [{
      Sid      = "PublicIpDefault"
      Effect   = "Deny"
      Action   = ["elasticloadbalancing:CreateLoadBalancer", "eks:CreateCluster"]
      Resource = "*"
      Condition = {
        ArnNotLike      = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
        StringNotEquals = { "elasticloadbalancing:Scheme" = "internal" }
        BoolIfExists    = { "eks:endpointPublicAccess" = "true" }
      }
    }]
    error_message = "only an internal load balancer and a cluster with a private endpoint may be made"
  }

  # A plain Bool: any other change to a cluster must go through.
  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "PublicIpCluster"] == [{
      Sid      = "PublicIpCluster"
      Effect   = "Deny"
      Action   = "eks:UpdateClusterConfig"
      Resource = "*"
      Condition = {
        ArnNotLike = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
        Bool       = { "eks:endpointPublicAccess" = "true" }
      }
    }]
    error_message = "a cluster's endpoint may not be made public later"
  }

  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "PublicIpDatabase"] == [{
      Sid      = "PublicIpDatabase"
      Effect   = "Deny"
      Action   = ["rds:Create*", "rds:Modify*", "rds:Restore*"]
      Resource = "*"
      Condition = {
        ArnNotLike = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
        Bool       = { "rds:PubliclyAccessible" = "true" }
      }
    }]
    error_message = "no public database"
  }

  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "PublicIpTask"] == [{
      Sid      = "PublicIpTask"
      Effect   = "Deny"
      Action   = ["ecs:Create*", "ecs:Update*", "ecs:RunTask", "ecs:StartTask"]
      Resource = "*"
      Condition = {
        ArnNotLike = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
        Bool       = { "ecs:auto-assign-public-ip" = "true" }
      }
    }]
    error_message = "no container task with a public address"
  }

  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "PublicIpApi"] == [{
      Sid      = "PublicIpApi"
      Effect   = "Deny"
      Action   = ["apigateway:POST", "apigateway:PUT"]
      Resource = "arn:aws:apigateway:*::/apis"
      Condition = {
        ArnNotLike = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
      }
    }]
    error_message = "no HTTP or WebSocket API, made or imported"
  }

  # A REST API is public when the request does not say, so this one matches without the key.
  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "PublicIpRestApi"] == [{
      Sid      = "PublicIpRestApi"
      Effect   = "Deny"
      Action   = "apigateway:POST"
      Resource = "arn:aws:apigateway:*::/restapis"
      Condition = {
        ArnNotLike                            = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
        "ForAnyValue:StringNotEqualsIfExists" = { "apigateway:Request/EndpointType" = "PRIVATE" }
      }
    }]
    error_message = "only a private REST API may be made"
  }

  # Any other change to an API does not carry the key, and must go through.
  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "PublicIpRestApiChange"] == [{
      Sid      = "PublicIpRestApiChange"
      Effect   = "Deny"
      Action   = ["apigateway:PATCH", "apigateway:PUT"]
      Resource = "arn:aws:apigateway:*::/restapis/*"
      Condition = {
        ArnNotLike                    = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
        "ForAnyValue:StringNotEquals" = { "apigateway:Request/EndpointType" = "PRIVATE" }
      }
    }]
    error_message = "a REST API may not be made public later"
  }
}

run "encryption" {
  command = plan

  # On every resource, an encrypted volume from an unencrypted snapshot would be denied too.
  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "Encryption"] == [{
      Sid      = "Encryption"
      Effect   = "Deny"
      Action   = ["ec2:CreateVolume", "ec2:RunInstances", "ec2:AttachVolume"]
      Resource = "arn:aws:ec2:*:*:volume/*"
      Condition = {
        ArnNotLike = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
        Bool       = { "ec2:Encrypted" = "false" }
      }
    }]
    error_message = "unencrypted volumes are denied"
  }

  # An Aurora instance says it is unencrypted whatever its cluster is, so only its cluster counts.
  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "EncryptionDatabase"] == [{
      Sid      = "EncryptionDatabase"
      Effect   = "Deny"
      Action   = "rds:CreateDBInstance"
      Resource = "arn:aws:rds:*:*:db:*"
      Condition = {
        ArnNotLike    = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
        BoolIfExists  = { "rds:StorageEncrypted" = "false" }
        StringNotLike = { "rds:DatabaseEngine" = ["aurora*", "docdb*", "neptune*"] }
      }
    }]
    error_message = "unencrypted database instances are denied, except in a cluster"
  }

  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "EncryptionCluster"] == [{
      Sid      = "EncryptionCluster"
      Effect   = "Deny"
      Action   = "rds:CreateDBCluster"
      Resource = "arn:aws:rds:*:*:cluster:*"
      Condition = {
        ArnNotLike   = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
        BoolIfExists = { "rds:StorageEncrypted" = "false" }
      }
    }]
    error_message = "unencrypted database clusters are denied, Aurora included"
  }

  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "EncryptionDefault"] == [{
      Sid      = "EncryptionDefault"
      Effect   = "Deny"
      Action   = ["ec2:DisableEbsEncryptionByDefault", "elasticfilesystem:CreateFileSystem"]
      Resource = "*"
      Condition = {
        ArnNotLike   = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
        BoolIfExists = { "elasticfilesystem:Encrypted" = "false" }
      }
    }]
    error_message = "unencrypted file systems are denied, also when the request does not say, and default volume encryption stays on"
  }
}

run "keys_and_trail" {
  command = plan

  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "Keys"] == [{
      Sid    = "Keys"
      Effect = "Deny"
      Action = [
        "iam:CreateUser", "iam:CreateAccessKey", "iam:CreateLoginProfile", "iam:CreateServiceSpecificCredential",
        "iam:UploadSigningCertificate",
      ]
      Resource = "*"
      Condition = {
        ArnNotLike = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
      }
    }]
    error_message = "no user, and no lasting key or password of one, may be created"
  }

  assert {
    condition = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s if s.Sid == "Trail"] == [{
      Sid    = "Trail"
      Effect = "Deny"
      Action = [
        "cloudtrail:CreateTrail", "cloudtrail:DeleteTrail", "cloudtrail:Put*", "cloudtrail:StopLogging", "cloudtrail:UpdateTrail",
      ]
      Resource = "arn:aws:cloudtrail:*:222233334444:trail/factory-audit"
      Condition = {
        ArnNotLike = { "aws:PrincipalArn" = "arn:aws:iam::222233334444:role/FactoryAdmin" }
      }
    }]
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
    condition     = !local.enforced.public_ip && local.enforced.identity_keys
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
    condition     = [for s in jsondecode(aws_organizations_policy.guardrails.content).Statement : s.Sid] == ["Regions", "RegionsKey", "RegionsSecret", "Factory", "FactoryRoles"]
    error_message = "only the regions and the factory's own protection are left"
  }
  assert {
    condition     = length(aws_organizations_policy.public_storage) == 0 && length(aws_organizations_policy_attachment.public_storage) == 0
    error_message = "public_storage = allowed applies no S3 policy"
  }
  assert {
    condition     = toset([for name, by_aws in local.enforced : name if by_aws]) == toset(["allowed_regions"])
    error_message = "only allowed_regions is still enforced by the cloud"
  }
}

# The hash is of older policies, as after a run that failed to update one.
run "stale_policies" {
  command = plan

  override_resource {
    target          = terraform_data.guarded
    override_during = plan
    values          = { output = "hash of older policies" }
  }

  assert {
    condition     = alltrue([for name, by in output.enforced_by : by == "pipeline"]) && length(output.enforced_by) == 7
    error_message = "nothing is claimed as enforced by AWS until today's policies are in place"
  }
  assert {
    condition     = output.cloud_id == "222233334444" && output.admin_role == "arn:aws:iam::222233334444:role/FactoryAdmin"
    error_message = "the outputs must name the new account, not the management account"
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

# ReadOnlyAccess and SecurityAudit read data too. The full list is here, so that an action cannot be
# dropped from the module unseen.
run "no_data" {
  command = plan

  variables {
    access = [
      { group_id = "906790d2-0000-0000-0000-000000000001", role = "reader" },
      { group_id = "906790d2-0000-0000-0000-000000000002", role = "auditor" },
      { group_id = "906790d2-0000-0000-0000-000000000003", role = "billing_reader" },
    ]
  }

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
    condition = { for role, p in aws_ssoadmin_permission_set_inline_policy.no_data : role => reverse(split("/", p.permission_set_arn))[0] } == {
      auditor = "ps-auditor000000000"
      reader  = "ps-reader0000000000"
    }
    error_message = "reader and auditor each have the denial on their own permission set"
  }
  assert {
    condition = alltrue([
      for p in aws_ssoadmin_permission_set_inline_policy.no_data :
      alltrue([for s in jsondecode(p.inline_policy).Statement : s.Effect == "Deny" && !can(s.Condition) && !can(s.NotAction)])
    ])
    error_message = "the inline policy only denies, always"
  }
  assert {
    condition = alltrue([
      for p in aws_ssoadmin_permission_set_inline_policy.no_data :
      alltrue([for s in jsondecode(p.inline_policy).Statement : s.Resource == "*" if s.Sid != "ApiKeys"])
    ])
    error_message = "data is denied on every resource, the state bucket included"
  }
  assert {
    condition = alltrue([
      for p in aws_ssoadmin_permission_set_inline_policy.no_data :
      toset(one([for s in jsondecode(p.inline_policy).Statement : s.Action if s.Sid == "Data"])) == toset([
        "aoss:APIAccessAll",
        "appsync:ListApiKeys",
        "athena:BatchGetQueryExecution",
        "athena:GetCalculationExecution*",
        "athena:GetQuery*",
        "athena:GetSession*",
        "bedrock:GetAgentMemory",
        "bedrock:GetInvocationStep",
        "bedrock:AgenticRetrieve*",
        "bedrock:Retrieve*",
        "cassandra:Select",
        "codeartifact:GetPackageVersionAsset",
        "codeartifact:ReadFromRepository",
        "codecommit:GetBlob",
        "codecommit:GetFile",
        "codecommit:GitPull",
        "cognito-idp:AdminGetUser",
        "cognito-idp:DescribeUserPoolClient",
        "cognito-idp:ListUsers",
        "cognito-idp:ListUsersInGroup",
        "dax:BatchGetItem",
        "dax:GetItem",
        "dax:Query",
        "dax:Scan",
        "dynamodb:BatchGetItem",
        "dynamodb:GetItem",
        "dynamodb:GetRecords",
        "dynamodb:PartiQLSelect",
        "dynamodb:Query",
        "dynamodb:Scan",
        "ebs:GetSnapshotBlock",
        "ec2:GetConsoleScreenshot",
        "ec2:GetPasswordData",
        "ecr-public:BatchGetImage",
        "ecr-public:GetDownloadUrlForLayer",
        "ecr:BatchGetImage",
        "ecr:GetDownloadUrlForLayer",
        "es:ESHttp*",
        "geo:BatchGetDevicePosition",
        "geo:GetDevicePosition*",
        "geo:ListDevicePositions",
        "glacier:GetJobOutput",
        "glue:BatchGetPartition",
        "glue:GetColumnStatistics*",
        "glue:GetConnection*",
        "glue:GetPartition*",
        "glue:GetStatement",
        "iot:GetRetainedMessage",
        "iot:GetThingShadow",
        "kafka-cluster:ReadData",
        "kinesis:GetRecords",
        "kinesis:SubscribeToShard",
        "kinesisvideo:GetClip",
        "kinesisvideo:GetDASHStreamingSessionURL",
        "kinesisvideo:GetHLSStreamingSessionURL",
        "kinesisvideo:GetImages",
        "kinesisvideo:GetMedia*",
        "lakeformation:GetDataAccess",
        "lakeformation:GetWorkUnitResults",
        "lambda:GetFunction",
        "lambda:GetLayerVersion*",
        "mediastore:GetObject",
        "neptune-db:GetStreamRecords",
        "neptune-db:ReadDataViaQuery",
        "neptune-graph:ReadDataViaQuery",
        "rds-data:*",
        "redshift-data:GetStatementResult*",
        "redshift-serverless:GetCredentials",
        "redshift:GetClusterCredentials*",
        "rekognition:Get*",
        "s3-object-lambda:GetObject*",
        "s3-outposts:GetObject*",
        "s3:GetDataAccess",
        "s3:GetObject*",
        "s3express:CreateSession",
        "s3tables:GetTableData",
        "s3vectors:GetVectors",
        "s3vectors:ListVectors",
        "s3vectors:QueryVectors",
        "sagemaker:BatchGetRecord",
        "sagemaker:GetRecord",
        "sdb:GetAttributes",
        "sdb:Select",
        "secretsmanager:BatchGetSecretValue",
        "secretsmanager:GetSecretValue",
        "ses:GetContact",
        "ses:ListContacts",
        "sqs:ReceiveMessage",
        "ssm:GetCommandInvocation",
        "ssm:GetParameter*",
        "ssm:ListCommandInvocations",
        "states:DescribeExecution",
        "states:GetExecutionHistory",
        "textract:Get*",
        "timestream:Select*",
        "transcribe:Get*",
      ])
    ])
    error_message = "every action that reads data is denied to both roles, and nothing else"
  }
  # An auditor checks configuration, so only a reader is kept from the settings that hold environment
  # variables and start-up scripts.
  assert {
    condition = {
      for role, p in aws_ssoadmin_permission_set_inline_policy.no_data :
      role => toset(flatten([for s in jsondecode(p.inline_policy).Statement : s.Action if s.Sid == "Settings"]))
      } == {
      auditor = toset([])
      reader = toset([
        "autoscaling:DescribeLaunchConfigurations",
        "batch:DescribeJobDefinitions",
        "codebuild:BatchGetBuilds",
        "codebuild:BatchGetProjects",
        "ec2:DescribeInstanceAttribute",
        "ec2:DescribeLaunchTemplateVersions",
        "ec2:GetLaunchTemplateData",
        "ecs:DescribeTaskDefinition",
        "elasticbeanstalk:DescribeConfigurationSettings",
        "lambda:GetFunctionConfiguration",
        "lambda:ListFunctions",
        "lambda:ListVersionsByFunction",
      ])
    }
    error_message = "a reader does not see environment variables or start-up scripts, and an auditor does"
  }
  assert {
    condition = alltrue([
      for p in aws_ssoadmin_permission_set_inline_policy.no_data :
      one([for s in jsondecode(p.inline_policy).Statement : s if s.Sid == "ApiKeys"]) == {
        Sid    = "ApiKeys"
        Effect = "Deny"
        Action = "apigateway:GET"
        Resource = [
          "arn:aws:apigateway:*::/apikeys",
          "arn:aws:apigateway:*::/apikeys/*",
          "arn:aws:apigateway:*::/usageplans/*/keys",
          "arn:aws:apigateway:*::/usageplans/*/keys/*",
        ]
      }
    ])
    error_message = "API Gateway shows no API keys, and everything else"
  }
  # Teams need them to run their app.
  assert {
    condition = alltrue(flatten([
      for p in aws_ssoadmin_permission_set_inline_policy.no_data : [
        for action in flatten([for s in jsondecode(p.inline_policy).Statement : s.Action]) :
        !contains(["*", "cloudtrail", "cloudwatch", "logs", "xray"], split(":", action)[0])
      ]
    ]))
    error_message = "logs and metrics stay readable"
  }
  # Identity Center takes at most 10,240 characters.
  assert {
    condition     = alltrue([for p in aws_ssoadmin_permission_set_inline_policy.no_data : length(p.inline_policy) <= 8000])
    error_message = "the inline policy keeps well below AWS's limit"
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
    condition     = !local.enforced.required_tags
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
