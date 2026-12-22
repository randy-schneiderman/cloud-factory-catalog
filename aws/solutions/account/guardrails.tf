# One service control policy (SCP) holds every guardrail that an SCP can enforce, and what protects
# the factory itself. README.md says what each statement stops and what it does not.
#
# Conditions on a key the request may not carry decide what happens then:
# - Bool does not match: the call goes through.
# - BoolIfExists, StringNotEquals and StringNotLike match: the call is denied.
# - ForAnyValue: does not match, unless the operator ends in IfExists.
locals {
  account_id = aws_organizations_account.this.id
  denied     = { for name in ["public_ip", "public_storage", "identity_keys"] : name => var.guardrails[name] == "denied" }

  # No statement may bind the factory's own role: it could never repair what it locks out.
  # aws:PrincipalArn is the ARN of the role, also for a session of it.
  exempt = { ArnNotLike = { "aws:PrincipalArn" = local.admin_role } }

  # Services with one endpoint for the whole world, in us-east-1 or us-west-2, and wafv2, which has
  # such a part. Regional services that others exempt too (acm, kms, config) are bound on purpose:
  # what they make sits in a region. The payer's own pages (payments, invoices, taxes) are not
  # listed either.
  global_actions = [
    "account:*",
    "artifact:*",
    "aws-marketplace:*",
    "billing:*",
    "budgets:*",
    "ce:*",
    "cloudfront:*",
    "cur:*",
    "ec2:DescribeRegions",
    "freetier:*",
    "globalaccelerator:*",
    "health:*",
    "iam:*",
    "organizations:*",
    "pricing:*",
    "route53:*",
    "route53domains:*",
    "s3:GetAccountPublic*",
    "s3:GetBucketLocation",
    "s3:ListAllMyBuckets",
    "shield:*",
    "sts:*",
    "support:*",
    "trustedadvisor:*",
    "wafv2:*",
  ]

  # Which statements apply.
  groups = [
    { on = true, statements = [
      {
        Sid       = "Regions"
        Effect    = "Deny"
        NotAction = local.global_actions
        Resource  = "*"
        Condition = merge(local.exempt, {
          StringNotEquals = { "aws:RequestedRegion" = var.guardrails.allowed_regions }
        })
      },
      # A copy of a key or a secret is ordered in its own region, so the region of the call does not
      # tell where the copy goes.
      {
        Sid      = "RegionsKey"
        Effect   = "Deny"
        Action   = "kms:ReplicateKey"
        Resource = "*"
        Condition = merge(local.exempt, {
          StringNotEquals = { "kms:ReplicaRegion" = var.guardrails.allowed_regions }
        })
      },
      {
        Sid      = "RegionsSecret"
        Effect   = "Deny"
        Action   = ["secretsmanager:CreateSecret", "secretsmanager:ReplicateSecretToRegions"]
        Resource = "*"
        Condition = merge(local.exempt, {
          "ForAnyValue:StringNotEquals" = { "secretsmanager:AddReplicaRegions" = var.guardrails.allowed_regions }
        })
      },
      # An account that leaves the organization, or is closed, drops every guardrail.
      {
        Sid    = "Factory"
        Effect = "Deny"
        Action = [
          "organizations:LeaveOrganization",
          "organizations:AcceptHandshake",
          "account:CloseAccount",
          "account:EnableRegion",
          "account:DisableRegion",
        ]
        Resource  = "*"
        Condition = local.exempt
      },
      # Everything but reading: change, delete, assume, pass, attach to, tag. The roles need not
      # exist yet, so nobody else can create them first. AssumeRoleWithWebIdentity is how the
      # pipeline signs in as factory-deploy; that role's own trust policy limits it.
      {
        Sid    = "FactoryRoles"
        Effect = "Deny"
        NotAction = [
          "iam:Generate*",
          "iam:Get*",
          "iam:List*",
          "iam:Simulate*",
          "sts:AssumeRoleWithWebIdentity",
          "sts:TagSession",
        ]
        Resource = [
          local.admin_role,
          "arn:aws:iam::${local.account_id}:role/factory-deploy",
          "arn:aws:iam::${local.account_id}:policy/factory-permissions-boundary",
          "arn:aws:iam::${local.account_id}:oidc-provider/token.actions.githubusercontent.com",
        ]
        Condition = local.exempt
      },
    ] },
    { on = local.denied.public_ip, statements = [
      # `boundary` sets VPC Block Public Access, which cuts the account's own VPCs off from internet
      # gateways, the default VPC included. Nobody may loosen it. Lightsail servers, function URLs
      # and CloudFront distributions are always public.
      {
        Sid    = "PublicIp"
        Effect = "Deny"
        Action = [
          "ec2:AcceptAddressTransfer",
          "ec2:AllocateAddress",
          "ec2:AssociateAddress",
          "ec2:AttachInternetGateway",
          "ec2:CreateDefaultVpc",
          "ec2:CreateNatGateway",
          "ec2:CreateVpcBlockPublicAccessExclusion",
          "ec2:ModifyVpcBlockPublicAccessExclusion",
          "ec2:ModifyVpcBlockPublicAccessOptions",
          "cloudfront:CreateDistribution*",
          "globalaccelerator:Create*",
          "lambda:CreateFunctionUrlConfig",
          "lightsail:Create*",
        ]
        Resource  = "*"
        Condition = local.exempt
      },
      # A plain Bool: a request that leaves the choice to the subnet goes through. Denying those
      # would also stop the built-in node pools of EKS Auto Mode.
      {
        Sid       = "PublicIpInterface"
        Effect    = "Deny"
        Action    = ["ec2:RunInstances", "ec2:ModifyNetworkInterfaceAttribute"]
        Resource  = "*"
        Condition = merge(local.exempt, { Bool = { "ec2:AssociatePublicIpAddress" = "true" } })
      },
      # A load balancer, of either API, and the endpoint of a cluster are public when the request does
      # not say. All conditions must match, and each matches a request without its key: so a load
      # balancer is judged by its scheme alone, and a cluster by its endpoint alone.
      {
        Sid      = "PublicIpDefault"
        Effect   = "Deny"
        Action   = ["elasticloadbalancing:CreateLoadBalancer", "eks:CreateCluster"]
        Resource = "*"
        Condition = merge(local.exempt, {
          StringNotEquals = { "elasticloadbalancing:Scheme" = "internal" }
          BoolIfExists    = { "eks:endpointPublicAccess" = "true" }
        })
      },
      # Other changes to a cluster do not carry the key, and go through.
      {
        Sid       = "PublicIpCluster"
        Effect    = "Deny"
        Action    = "eks:UpdateClusterConfig"
        Resource  = "*"
        Condition = merge(local.exempt, { Bool = { "eks:endpointPublicAccess" = "true" } })
      },
      {
        Sid       = "PublicIpDatabase"
        Effect    = "Deny"
        Action    = ["rds:Create*", "rds:Modify*", "rds:Restore*"]
        Resource  = "*"
        Condition = merge(local.exempt, { Bool = { "rds:PubliclyAccessible" = "true" } })
      },
      {
        Sid       = "PublicIpTask"
        Effect    = "Deny"
        Action    = ["ecs:Create*", "ecs:Update*", "ecs:RunTask", "ecs:StartTask"]
        Resource  = "*"
        Condition = merge(local.exempt, { Bool = { "ecs:auto-assign-public-ip" = "true" } })
      },
      # API Gateway names its actions by HTTP method. An HTTP or WebSocket API cannot be private;
      # PUT imports one.
      {
        Sid       = "PublicIpApi"
        Effect    = "Deny"
        Action    = ["apigateway:POST", "apigateway:PUT"]
        Resource  = "arn:aws:apigateway:*::/apis"
        Condition = local.exempt
      },
      # A REST API is public when the request does not say. Later changes only carry the key when
      # they change the type.
      {
        Sid      = "PublicIpRestApi"
        Effect   = "Deny"
        Action   = "apigateway:POST"
        Resource = "arn:aws:apigateway:*::/restapis"
        Condition = merge(local.exempt, {
          "ForAnyValue:StringNotEqualsIfExists" = { "apigateway:Request/EndpointType" = "PRIVATE" }
        })
      },
      {
        Sid      = "PublicIpRestApiChange"
        Effect   = "Deny"
        Action   = ["apigateway:PATCH", "apigateway:PUT"]
        Resource = "arn:aws:apigateway:*::/restapis/*"
        Condition = merge(local.exempt, {
          "ForAnyValue:StringNotEquals" = { "apigateway:Request/EndpointType" = "PRIVATE" }
        })
      },
    ] },
    { on = local.denied.identity_keys, statements = [
      # The last three are for users made while an exception was in force.
      {
        Sid    = "Keys"
        Effect = "Deny"
        Action = [
          "iam:CreateUser",
          "iam:CreateAccessKey",
          "iam:CreateLoginProfile",
          "iam:CreateServiceSpecificCredential",
          "iam:UploadSigningCertificate",
        ]
        Resource  = "*"
        Condition = local.exempt
      },
    ] },
    { on = var.guardrails.encryption_at_rest == "required", statements = [
      # Only on volumes: a snapshot carries the same key, and an encrypted volume may be made from
      # an unencrypted one.
      {
        Sid       = "Encryption"
        Effect    = "Deny"
        Action    = ["ec2:CreateVolume", "ec2:RunInstances", "ec2:AttachVolume"]
        Resource  = "arn:aws:ec2:*:*:volume/*"
        Condition = merge(local.exempt, { Bool = { "ec2:Encrypted" = "false" } })
      },
      # An instance of a cluster is encrypted as its cluster is, whatever its own request says. The
      # resource is named because the other resources of a request may not carry the key.
      {
        Sid      = "EncryptionDatabase"
        Effect   = "Deny"
        Action   = "rds:CreateDBInstance"
        Resource = "arn:aws:rds:*:*:db:*"
        Condition = merge(local.exempt, {
          BoolIfExists  = { "rds:StorageEncrypted" = "false" }
          StringNotLike = { "rds:DatabaseEngine" = ["aurora*", "docdb*", "neptune*"] }
        })
      },
      {
        Sid       = "EncryptionCluster"
        Effect    = "Deny"
        Action    = "rds:CreateDBCluster"
        Resource  = "arn:aws:rds:*:*:cluster:*"
        Condition = merge(local.exempt, { BoolIfExists = { "rds:StorageEncrypted" = "false" } })
      },
      # File systems, and switching off default volume encryption: a request to switch it off does
      # not carry the key, so it always matches. `boundary` switches it on. It also covers the
      # volumes that AWS services make under their own roles, which no SCP binds.
      {
        Sid       = "EncryptionDefault"
        Effect    = "Deny"
        Action    = ["ec2:DisableEbsEncryptionByDefault", "elasticfilesystem:CreateFileSystem"]
        Resource  = "*"
        Condition = merge(local.exempt, { BoolIfExists = { "elasticfilesystem:Encrypted" = "false" } })
      },
    ] },
    { on = var.guardrails.audit_logs == "central", statements = [
      # `boundary` creates the trail. In every region, so that no other trail takes its name.
      {
        Sid    = "Trail"
        Effect = "Deny"
        Action = [
          "cloudtrail:CreateTrail",
          "cloudtrail:DeleteTrail",
          "cloudtrail:Put*",
          "cloudtrail:StopLogging",
          "cloudtrail:UpdateTrail",
        ]
        Resource  = "arn:aws:cloudtrail:*:${local.account_id}:trail/factory-audit"
        Condition = local.exempt
      },
    ] },
  ]

  # Both documents as they should be. aws_organizations_policy keeps the planned text, so the
  # resources themselves do not tell whether an update went through.
  guardrails_document = jsonencode({
    Version   = "2012-10-17"
    Statement = flatten([for group in local.groups : group.statements if group.on])
  })
  public_storage_document = jsonencode({
    s3_attributes = { public_access_block_configuration = { "@@assign" = "all" } }
  })
}

# Whatever happens to this module, Terraform never deletes this policy or takes it off the account:
# removing the module block would do so before it even tried to remove the account.
resource "aws_organizations_policy" "guardrails" {
  name         = "factory-${var.boundary.id}"
  type         = "SERVICE_CONTROL_POLICY"
  skip_destroy = true
  content      = local.guardrails_document

  # The S3 policy goes on first, and comes off last. So a run that fails halfway has never lifted a
  # guardrail here that enforced_by, which then keeps its old value, still claims.
  depends_on = [aws_organizations_policy_attachment.public_storage]
}

# A changed guardrail updates the policy in place, so it never comes off the account. If the
# attachment itself has to be replaced, the new one comes first.
resource "aws_organizations_policy_attachment" "guardrails" {
  policy_id    = aws_organizations_policy.guardrails.id
  target_id    = aws_organizations_account.this.id
  skip_destroy = true

  lifecycle {
    create_before_destroy = true
  }
}

# Blocks public access to every bucket of the account, whatever the bucket's own settings are.
# An exception has to take it off, so it has no skip_destroy.
resource "aws_organizations_policy" "public_storage" {
  count = local.denied.public_storage ? 1 : 0

  name    = "factory-${var.boundary.id}-storage"
  type    = "S3_POLICY"
  content = local.public_storage_document
}

resource "aws_organizations_policy_attachment" "public_storage" {
  count = local.denied.public_storage ? 1 : 0

  policy_id = aws_organizations_policy.public_storage[0].id
  target_id = aws_organizations_account.this.id

  lifecycle {
    create_before_destroy = true
  }
}

# Written only after every policy is in place and attached. outputs.tf compares it with what it should
# hold now.
resource "terraform_data" "guarded" {
  input = local.guarded_by

  depends_on = [
    aws_organizations_policy_attachment.guardrails,
    aws_organizations_policy_attachment.public_storage,
  ]
}
