# The readers' workgroup has this name. The other names below start with it or are built alike.
module "warehouse_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 118 # leaves room for ".transform" in Athena's 128
}

module "lock_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = "${var.name}.lock"
  max_length = 512
}

locals {
  lists = ["ingest", "transform", "reader"]
}

module "policy_name" {
  source   = "../../modules/names"
  for_each = toset(local.lists)

  pattern    = var.context.naming.pattern
  name       = "${var.name}-${each.key}"
  max_length = 128
}

# Files come in here, and move to the archive class after a while.
module "landing" {
  source = "../../modules/object-store"

  context            = var.context
  name               = "${var.name}-landing"
  archive_after_days = var.archive_after_days
}

module "curated" {
  source = "../../modules/object-store"

  context = var.context
  name    = "${var.name}-curated"
}

module "results" {
  source = "../../modules/object-store"

  context           = var.context
  name              = "${var.name}-query-results"
  expire_after_days = 30
}

locals {
  account = var.context.boundary.cloud_id
  region  = var.context.boundary.region

  warehouse = module.warehouse_name.value
  # One workgroup for readers and one for transforms: whoever may use a workgroup can fetch the
  # results of every query in it, and a transform's queries read landing data.
  workgroups = {
    read      = local.warehouse
    transform = "${local.warehouse}.transform"
  }

  # Glue and Athena take lower case, digits and underscores without quoting.
  databases = { for key in ["landing", "curated"] :
    key => "${replace(lower(local.warehouse), "/[^a-z0-9_]/", "_")}_${key}"
  }
  buckets = {
    landing = module.landing.bucket
    curated = module.curated.bucket
  }
}

# The data's tables. With Lake Formation's defaults, which a new account has, IAM alone decides who
# may use them.
resource "aws_glue_catalog_database" "this" {
  for_each = local.databases

  name         = each.value
  description  = "${each.key} data of ${var.name}"
  location_uri = "s3://${local.buckets[each.key]}/"

  # Deleting a database deletes its tables, and a new name means a new database.
  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_athena_workgroup" "this" {
  for_each = local.workgroups

  name        = each.value
  description = "${each.key} queries of ${var.name}"
  # With its history and saved queries. The lock below is what stops a removal by mistake.
  force_destroy = true

  configuration {
    # A query cannot choose another place or other encryption for its results.
    enforce_workgroup_configuration    = true
    publish_cloudwatch_metrics_enabled = true
    bytes_scanned_cutoff_per_query     = var.query_limit_gb * 1024 * 1024 * 1024

    result_configuration {
      output_location       = "s3://${module.results.bucket}/${each.key}/"
      expected_bucket_owner = local.account

      encryption_configuration {
        encryption_option = "SSE_S3"
      }
    }
  }
}

# Who may use it. One policy for each list, attached to each role it names, so its size does not grow
# with the list. The item makes no role of its own. S3's and Glue's resource policies are not used:
# a bucket has one policy, which object-store owns, and an account has one Glue policy.
locals {
  glue = "arn:aws:glue:${local.region}:${local.account}"
  glue_resources = { for key, name in local.databases :
    key => ["${local.glue}:database/${name}", "${local.glue}:table/${name}/*"]
  }

  glue_read = [
    "glue:BatchGetPartition",
    "glue:GetDatabase",
    "glue:GetDatabases",
    "glue:GetPartition",
    "glue:GetPartitions",
    "glue:GetTable",
    "glue:GetTableVersion",
    "glue:GetTableVersions",
    "glue:GetTables",
  ]
  glue_write = [
    "glue:BatchCreatePartition",
    "glue:BatchDeletePartition",
    "glue:BatchDeleteTable",
    "glue:CreatePartition",
    "glue:CreateTable",
    "glue:DeletePartition",
    "glue:DeleteTable",
    "glue:DeleteTableVersion",
    "glue:UpdatePartition",
    "glue:UpdateTable",
  ]

  athena_actions = [
    "athena:BatchGetQueryExecution",
    "athena:GetQueryExecution",
    "athena:GetQueryResults",
    "athena:GetQueryResultsStream",
    "athena:GetQueryRuntimeStatistics",
    "athena:GetWorkGroup",
    "athena:ListQueryExecutions",
    "athena:StartQueryExecution",
    "athena:StopQueryExecution",
  ]
  # What query tools ask for beside the queries. Glue's permissions still decide what they see.
  athena_catalog = {
    Effect = "Allow"
    Action = [
      "athena:GetDataCatalog",
      "athena:GetDatabase",
      "athena:GetTableMetadata",
      "athena:ListDatabases",
      "athena:ListTableMetadata",
    ]
    Resource = ["arn:aws:athena:${local.region}:${local.account}:datacatalog/AwsDataCatalog"]
  }
  # Athena asks for the database named default. Its tables stay out of reach.
  glue_default = {
    Effect   = "Allow"
    Action   = ["glue:GetDatabase", "glue:GetDatabases"]
    Resource = ["${local.glue}:catalog", "${local.glue}:database/default"]
  }

  # Athena needs the results bucket too. Readers list only their own folder of it: the names in the
  # other folder are the IDs of the transforms' queries. S3 has no such condition for the list of
  # unfinished uploads. Not proven live: that Athena asks for no other list.
  results_bucket = {
    transform = [
      {
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation", "s3:ListBucket", "s3:ListBucketMultipartUploads"]
        Resource = [module.results.arn]
      },
    ]
    read = [
      {
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation", "s3:ListBucketMultipartUploads"]
        Resource = [module.results.arn]
      },
      {
        Effect    = "Allow"
        Action    = ["s3:ListBucket"]
        Resource  = [module.results.arn]
        Condition = { StringLike = { "s3:prefix" = ["read/*"] } }
      },
    ]
  }

  # What running a query needs, in one workgroup and its own folder of the results.
  query = { for key, name in local.workgroups : key => concat([
    {
      Effect   = "Allow"
      Action   = local.athena_actions
      Resource = ["arn:aws:athena:${local.region}:${local.account}:workgroup/${name}"]
    },
    local.athena_catalog,
    local.glue_default,
    ], local.results_bucket[key], [
    {
      Effect   = "Allow"
      Action   = ["s3:AbortMultipartUpload", "s3:GetObject", "s3:ListMultipartUploadParts", "s3:PutObject"]
      Resource = ["${module.results.arn}/${key}/*"]
    },
  ]) }

  statements = {
    # Adds files. It cannot list, read or delete them.
    ingest = [
      {
        Effect   = "Allow"
        Action   = ["s3:AbortMultipartUpload", "s3:ListMultipartUploadParts", "s3:PutObject"]
        Resource = ["${module.landing.arn}/*"]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation"]
        Resource = [module.landing.arn]
      },
    ]

    transform = concat([
      {
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation", "s3:ListBucket", "s3:ListBucketMultipartUploads"]
        Resource = [module.landing.arn, module.curated.arn]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = ["${module.landing.arn}/*"]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:AbortMultipartUpload", "s3:DeleteObject", "s3:GetObject", "s3:ListMultipartUploadParts", "s3:PutObject"]
        Resource = ["${module.curated.arn}/*"]
      },
      {
        Effect   = "Allow"
        Action   = concat(local.glue_read, local.glue_write)
        Resource = concat(["${local.glue}:catalog"], local.glue_resources.landing, local.glue_resources.curated)
      },
      ], local.query.transform, [
      # A plain CREATE TABLE AS SELECT stores the table's files here, where they are deleted after
      # 30 days, and readers cannot read them. Refused, so that it fails at once. The second /* leaves
      # a manifest directly under tables/ alone. Both folders, for a role in both lists. Not proven live.
      {
        Effect   = "Deny"
        Action   = ["s3:PutObject"]
        Resource = [for folder in ["read", "transform"] : "${module.results.arn}/${folder}/tables/*/*"]
      },
    ])

    reader = concat([
      {
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation", "s3:ListBucket"]
        Resource = [module.curated.arn]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = ["${module.curated.arn}/*"]
      },
      {
        Effect   = "Allow"
        Action   = local.glue_read
        Resource = concat(["${local.glue}:catalog"], local.glue_resources.curated)
      },
    ], local.query.read)
  }
}

resource "aws_iam_policy" "this" {
  for_each = local.statements

  name        = module.policy_name[each.key].value
  description = "What ${each.key}_identities of ${var.name} may do."
  policy      = jsonencode({ Version = "2012-10-17", Statement = each.value })

  lifecycle {
    # The factory's own roles and policies are named factory..., and guardrails protect them.
    precondition {
      condition     = !startswith(lower(module.policy_name[each.key].value), "factory")
      error_message = "The policy would be named ${module.policy_name[each.key].value}: names starting with factory are kept for the factory's own."
    }
  }
}

# A role is named by the last part of its ARN. variables.tf refuses paths, so it is the role meant.
resource "aws_iam_role_policy_attachment" "ingest" {
  for_each = toset(var.ingest_identities)

  role       = element(split("/", each.value), 1)
  policy_arn = aws_iam_policy.this["ingest"].arn
}

resource "aws_iam_role_policy_attachment" "transform" {
  for_each = toset(var.transform_identities)

  role       = element(split("/", each.value), 1)
  policy_arn = aws_iam_policy.this["transform"].arn
}

resource "aws_iam_role_policy_attachment" "reader" {
  for_each = toset(var.reader_identities)

  role       = element(split("/", each.value), 1)
  policy_arn = aws_iam_policy.this["reader"].arn
}

# The lock: an empty log group that AWS refuses to delete while its protection is on. A run that
# takes the item out of the app spec destroys it first, since it depends on everything else, and
# stops there. prevent_destroy alone would not do: it goes with the module.
resource "aws_cloudwatch_log_group" "lock" {
  name                        = module.lock_name.value
  retention_in_days           = 1
  deletion_protection_enabled = true

  lifecycle {
    prevent_destroy = true
  }

  depends_on = [
    module.landing,
    module.curated,
    module.results,
    aws_glue_catalog_database.this,
    aws_athena_workgroup.this,
    aws_iam_policy.this,
    aws_iam_role_policy_attachment.ingest,
    aws_iam_role_policy_attachment.transform,
    aws_iam_role_policy_attachment.reader,
  ]
}
