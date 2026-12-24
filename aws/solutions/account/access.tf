# People get read-only access through IAM Identity Center. Its instance belongs to the management
# account and is found only in its home region, which is the provider's region here.
locals {
  # The managed policy of each role. All are read-only. The first two also read data, which no_data
  # takes away.
  read_policies = {
    reader         = "arn:aws:iam::aws:policy/ReadOnlyAccess"
    auditor        = "arn:aws:iam::aws:policy/SecurityAudit"
    billing_reader = "arn:aws:iam::aws:policy/AWSBillingReadOnlyAccess"
  }

  roles        = toset([for grant in var.access : grant.role])
  identity_arn = one(data.aws_ssoadmin_instances.this.arns)

  # What reads the data inside a resource, or a secret. A denied action that the managed policies do
  # not allow does no harm. Logs and metrics stay readable.
  data_reads = [
    # Objects, in every bucket, the one with the Terraform state included.
    "s3:GetDataAccess",
    "s3:GetObject*",
    "s3-object-lambda:GetObject*",
    "s3-outposts:GetObject*",
    "s3express:CreateSession",
    "s3tables:GetTableData",
    "s3vectors:GetVectors",
    "s3vectors:ListVectors",
    "s3vectors:QueryVectors",
    "glacier:GetJobOutput",
    "mediastore:GetObject",
    # Databases, search and query results.
    "aoss:APIAccessAll",
    "athena:BatchGetQueryExecution",
    "athena:GetCalculationExecution*",
    "athena:GetQuery*",
    "athena:GetSession*",
    "cassandra:Select",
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
    "es:ESHttp*",
    "glue:BatchGetPartition",
    "glue:GetColumnStatistics*",
    "glue:GetConnection*",
    "glue:GetPartition*",
    "glue:GetStatement",
    "lakeformation:GetDataAccess",
    "lakeformation:GetWorkUnitResults",
    "neptune-db:GetStreamRecords",
    "neptune-db:ReadDataViaQuery",
    "neptune-graph:ReadDataViaQuery",
    "rds-data:*",
    "redshift:GetClusterCredentials*",
    "redshift-data:GetStatementResult*",
    "redshift-serverless:GetCredentials",
    "sagemaker:BatchGetRecord",
    "sagemaker:GetRecord",
    "sdb:GetAttributes",
    "sdb:Select",
    "timestream:Select*",
    # Messages, streams and what a workflow passes on.
    "kafka-cluster:ReadData",
    "kinesis:GetRecords",
    "kinesis:SubscribeToShard",
    "kinesisvideo:GetClip",
    "kinesisvideo:GetDASHStreamingSessionURL",
    "kinesisvideo:GetHLSStreamingSessionURL",
    "kinesisvideo:GetImages",
    "kinesisvideo:GetMedia*",
    "sqs:ReceiveMessage",
    "states:DescribeExecution",
    "states:GetExecutionHistory",
    # Disks and screens.
    "ebs:GetSnapshotBlock",
    "ec2:GetConsoleScreenshot",
    # Secrets, parameters, keys and the output of commands.
    "appsync:ListApiKeys",
    "cognito-idp:DescribeUserPoolClient",
    "ec2:GetPasswordData",
    "secretsmanager:BatchGetSecretValue",
    "secretsmanager:GetSecretValue",
    "ssm:GetCommandInvocation",
    "ssm:GetParameter*",
    "ssm:ListCommandInvocations",
    # Code, images and packages.
    "codeartifact:GetPackageVersionAsset",
    "codeartifact:ReadFromRepository",
    "codecommit:GetBlob",
    "codecommit:GetFile",
    "codecommit:GitPull",
    "ecr:BatchGetImage",
    "ecr:GetDownloadUrlForLayer",
    "ecr-public:BatchGetImage",
    "ecr-public:GetDownloadUrlForLayer",
    "lambda:GetFunction",
    "lambda:GetLayerVersion*",
    # People, devices and what AI services read or remember.
    "bedrock:GetAgentMemory",
    "bedrock:GetInvocationStep",
    "bedrock:AgenticRetrieve*",
    "bedrock:Retrieve*",
    "cognito-idp:AdminGetUser",
    "cognito-idp:ListUsers",
    "cognito-idp:ListUsersInGroup",
    "geo:BatchGetDevicePosition",
    "geo:GetDevicePosition*",
    "geo:ListDevicePositions",
    "iot:GetRetainedMessage",
    "iot:GetThingShadow",
    "rekognition:Get*",
    "ses:GetContact",
    "ses:ListContacts",
    "textract:Get*",
    "transcribe:Get*",
  ]

  # Settings with environment variables or start-up scripts, where secrets often end up. AWS shows
  # those only together with the rest of the settings. Denied to a reader, but not to an auditor, whose
  # work is to check settings.
  settings_reads = [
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
  ]
}

data "aws_ssoadmin_instances" "this" {
  lifecycle {
    postcondition {
      condition     = length(self.arns) == 1
      error_message = "No IAM Identity Center instance in this region, or more than one. Enable Identity Center for the organization, and set factory_state.region in the company spec to its home region."
    }
  }
}

# Names are shared by the whole Identity Center instance and hold at most 32 characters.
resource "aws_ssoadmin_permission_set" "this" {
  for_each = local.roles

  name         = "${each.key}-${substr(sha256(var.boundary.id), 0, 6)}"
  description  = "${each.key} of ${var.boundary.id}"
  instance_arn = local.identity_arn
}

# People see resources, never the data inside them, nor the Terraform state.
resource "aws_ssoadmin_permission_set_inline_policy" "no_data" {
  for_each = setintersection(local.roles, ["reader", "auditor"])

  instance_arn       = local.identity_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.key].arn
  inline_policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Sid      = "Data"
        Effect   = "Deny"
        Action   = local.data_reads
        Resource = "*"
      },
      {
        # Every read in API Gateway is the one action GET, so only the path tells them apart.
        Sid    = "ApiKeys"
        Effect = "Deny"
        Action = "apigateway:GET"
        Resource = [
          "arn:aws:apigateway:*::/apikeys",
          "arn:aws:apigateway:*::/apikeys/*",
          "arn:aws:apigateway:*::/usageplans/*/keys",
          "arn:aws:apigateway:*::/usageplans/*/keys/*",
        ]
      },
      ],
      # A for expression, because both branches of a conditional must have the same type.
      [for role in ["reader"] : {
        Sid      = "Settings"
        Effect   = "Deny"
        Action   = local.settings_reads
        Resource = "*"
      } if role == each.key],
    )
  })
}

resource "aws_ssoadmin_managed_policy_attachment" "this" {
  for_each = local.roles

  instance_arn       = local.identity_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.key].arn
  managed_policy_arn = local.read_policies[each.key]

  # The denial comes first.
  depends_on = [aws_ssoadmin_permission_set_inline_policy.no_data]
}

resource "aws_ssoadmin_account_assignment" "this" {
  for_each = { for grant in var.access : "${grant.role}/${grant.group_id}" => grant }

  instance_arn       = local.identity_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.value.role].arn
  principal_type     = "GROUP"
  principal_id       = each.value.group_id
  target_type        = "AWS_ACCOUNT"
  target_id          = aws_organizations_account.this.id

  # Nobody gets in before the guardrails hold and data is denied.
  depends_on = [
    aws_ssoadmin_permission_set_inline_policy.no_data,
    aws_ssoadmin_managed_policy_attachment.this,
    aws_organizations_policy_attachment.guardrails,
    aws_organizations_policy_attachment.public_storage,
  ]
}
