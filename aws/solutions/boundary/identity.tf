# The role the team's pipeline runs as, and what neither it nor any role it makes can do. README.md
# says what stays possible.
locals {
  iam_arn      = "arn:aws:iam::${var.boundary.cloud_id}"
  admin_role   = "${local.iam_arn}:role/FactoryAdmin"
  deploy_role  = "${local.iam_arn}:role/factory-deploy"
  boundary_arn = "${local.iam_arn}:policy/factory-permissions-boundary"
  github       = "token.actions.githubusercontent.com"
  provider_arn = "${local.iam_arn}:oidc-provider/${local.github}"

  # The settings of guardrails.tf. An action is denied only while its setting is in force: under an
  # exception the team may choose.
  protected_settings = concat(
    var.guardrails.encryption_at_rest == "required" ? ["ec2:DisableEbsEncryptionByDefault"] : [],
    # Enabling is also how the block on snapshots is loosened to new ones only.
    var.guardrails.public_storage == "denied" ? [
      "ec2:DisableImageBlockPublicAccess",
      "ec2:DisableSnapshotBlockPublicAccess",
      "ec2:EnableSnapshotBlockPublicAccess",
    ] : [],
  )

  # Every statement is an explicit deny, which no other policy can undo.
  limits = concat([
    # Everything but reading: change, delete, assume, pass, tag, new versions of the policy. The rest
    # are administrator roles that AWS or the company may add to an account, and the path kept for the
    # company's own roles. They do not carry the permissions boundary, so whoever could change their
    # trust would be free of it.
    {
      Sid       = "Factory"
      Effect    = "Deny"
      NotAction = ["iam:Generate*", "iam:Get*", "iam:List*", "iam:Simulate*"]
      Resource = [
        local.admin_role,
        local.deploy_role,
        local.boundary_arn,
        local.provider_arn,
        "${local.iam_arn}:role/AWSCloudFormationStackSetExecutionRole",
        "${local.iam_arn}:role/AWSControlTowerExecution",
        "${local.iam_arn}:role/AWSAFTExecution",
        "${local.iam_arn}:role/AWSAFTService",
        "${local.iam_arn}:role/OrganizationAccountAccessRole",
        "${local.iam_arn}:role/company/*",
        "${local.iam_arn}:role/stacksets-exec-*",
      ]
    },
    # StringNotEquals also matches a request without the key: no boundary at all. When a policy is
    # attached or written, the key holds the boundary the role already has.
    {
      Sid    = "RoleLimits"
      Effect = "Deny"
      Action = [
        "iam:AttachRolePolicy",
        "iam:AttachUserPolicy",
        "iam:CreateRole",
        "iam:CreateUser",
        "iam:PutRolePermissionsBoundary",
        "iam:PutRolePolicy",
        "iam:PutUserPermissionsBoundary",
        "iam:PutUserPolicy",
      ]
      Resource  = "*"
      Condition = { StringNotEquals = { "iam:PermissionsBoundary" = local.boundary_arn } }
    },
    {
      Sid      = "RoleLimitsRemoval"
      Effect   = "Deny"
      Action   = ["iam:DeleteRolePermissionsBoundary", "iam:DeleteUserPermissionsBoundary"]
      Resource = "*"
    },
    {
      Sid       = "State"
      Effect    = "Deny"
      NotAction = local.state_actions
      Resource  = [local.state_arn, "${local.state_arn}/*"]
    },
    {
      Sid       = "Trail"
      Effect    = "Deny"
      NotAction = ["cloudtrail:Describe*", "cloudtrail:Get*", "cloudtrail:List*"]
      Resource  = "arn:aws:cloudtrail:*:${var.boundary.cloud_id}:trail/${local.trail_name}"
    },
    # Other changes to an organization work only from its management account.
    {
      Sid    = "Account"
      Effect = "Deny"
      Action = [
        "account:Accept*",
        "account:Close*",
        "account:Delete*",
        "account:Disable*",
        "account:Enable*",
        "account:Put*",
        "account:Start*",
        "organizations:Accept*",
        "organizations:Leave*",
      ]
      Resource = "*"
    },
    # The last seven connect a VPC to a network outside it, through Cloud WAN or VPC Lattice.
    # Joining a subnet and managing security groups stay possible. The names are cut so that no
    # Describe or Get action matches.
    {
      Sid    = "Network"
      Effect = "Deny"
      Action = [
        "ec2:AcceptTransitGateway*",
        "ec2:AcceptVpcPeering*",
        "ec2:Associate*Gateway*",
        "ec2:AssociateDhcpOptions",
        "ec2:AssociateRoute*",
        "ec2:AssociateSubnet*",
        "ec2:AssociateVpc*",
        "ec2:Attach*Gateway",
        "ec2:Create*Gateway*",
        "ec2:Create*NetworkAcl*",
        "ec2:Create*Route*",
        "ec2:Create*Subnet*",
        "ec2:Create*Vpc",
        "ec2:Create*VpcBlock*",
        "ec2:Create*VpcEncryption*",
        "ec2:Create*VpcPeering*",
        "ec2:Create*Vpn*",
        "ec2:Delete*Gateway*",
        "ec2:Delete*NetworkAcl*",
        "ec2:Delete*Route*",
        "ec2:Delete*Subnet*",
        "ec2:Delete*Vpc",
        "ec2:Delete*VpcBlock*",
        "ec2:Delete*VpcEncryption*",
        "ec2:Delete*VpcPeering*",
        "ec2:Delete*Vpn*",
        "ec2:Detach*Gateway",
        "ec2:Disable*Route*",
        "ec2:Disassociate*Gateway*",
        "ec2:DisassociateRoute*",
        "ec2:DisassociateSubnet*",
        "ec2:DisassociateVpc*",
        "ec2:Enable*Route*",
        "ec2:Modify*Gateway*",
        "ec2:Modify*Route*",
        "ec2:Modify*Subnet*",
        "ec2:Modify*Vpn*",
        "ec2:ModifyVpcAttribute",
        "ec2:ModifyVpcBlock*",
        "ec2:Modify*VpcEncryption*",
        "ec2:ModifyVpcPeering*",
        "ec2:ModifyVpcTenancy",
        "ec2:RejectVpcPeering*",
        "ec2:Replace*Route*",
        "ec2:ReplaceNetworkAcl*",
        "networkmanager:AcceptAttachment",
        "networkmanager:Create*Attachment",
        "networkmanager:Create*Peering",
        "networkmanager:UpdateVpcAttachment",
        "vpc-lattice:CreateResourceGateway",
        "vpc-lattice:CreateServiceNetworkVpc*",
        "vpc-lattice:UpdateServiceNetworkVpc*",
      ]
      Resource = "*"
    },
    ], length(local.protected_settings) == 0 ? [] : [{
      Sid      = "Guardrails"
      Effect   = "Deny"
      Action   = local.protected_settings
      Resource = "*"
  }])
}

# Every role in the account but FactoryAdmin carries this. A changed document becomes a new version
# at once, for all of them. A changed name, path or description would replace the policy, which would
# take the limits off.
resource "aws_iam_policy" "boundary" {
  name        = "factory-permissions-boundary"
  path        = "/"
  description = "The most any role in this account can do. Made by the cloud factory."
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = concat([{ Sid = "Allow", Effect = "Allow", Action = "*", Resource = "*" }], local.limits)
  })

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://${local.github}"
  client_id_list = ["sts.amazonaws.com"]
}

resource "aws_iam_role" "deploy" {
  name                 = "factory-deploy"
  path                 = "/"
  description          = "The team's pipeline signs in as this role."
  permissions_boundary = local.boundary_arn
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = local.provider_arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${local.github}:aud" = "sts.amazonaws.com"
          "${local.github}:sub" = var.deploy_subject
        }
      }
    }]
  })

  depends_on = [aws_iam_policy.boundary, aws_iam_openid_connect_provider.github]
}

# The limits a second time, on the role itself.
resource "aws_iam_role_policy" "deploy" {
  name = "factory-limits"
  role = aws_iam_role.deploy.name
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = local.limits
  })
}

# Last of all: the team can do nothing before every protection is in place.
resource "aws_iam_role_policy_attachment" "deploy" {
  role       = aws_iam_role.deploy.name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"

  depends_on = [
    aws_iam_role_policy.deploy,
    aws_s3_bucket_policy.state,
    aws_s3_bucket_versioning.state,
    aws_s3_bucket_lifecycle_configuration.state,
    aws_s3_bucket_server_side_encryption_configuration.state,
    aws_cloudtrail.audit,
    aws_vpc_block_public_access_options.this,
    aws_ebs_encryption_by_default.this,
    aws_ebs_snapshot_block_public_access.this,
    aws_ec2_image_block_public_access.this,
  ]
}
