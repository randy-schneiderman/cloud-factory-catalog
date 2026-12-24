locals {
  account = var.context.boundary.cloud_id
  region  = var.context.boundary.region

  # The names every cloud uses. DATABASE_SECRET names the secret; the app reads the password itself.
  variables = merge(var.variables, {
    DATABASE_HOST     = module.postgres.host
    DATABASE_NAME     = module.postgres.database
    DATABASE_USER     = module.postgres.user
    DATABASE_AUTH     = "secret"
    DATABASE_SECRET   = module.postgres.secret_arn
    SEARCH_ENDPOINT   = module.postgres.host # the index is in the database
    DOCUMENTS_STORAGE = module.documents.bucket
    MODEL             = var.model
    EMBEDDING_MODEL   = var.embedding_model

    # AWS's SDKs read one or the other. ECS sets both itself, by its documentation; this makes sure.
    AWS_REGION         = local.region
    AWS_DEFAULT_REGION = local.region
  })

  # Contract: obey the guardrail's value, whoever enforces it.
  allowed_regions = try(var.context.guardrails.allowed_regions.value, [local.region])
  profiles        = "arn:aws:bedrock:${local.region}:${local.account}:inference-profile"
  invoke          = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]

  # A setting holds the ID of a model, or that of a regional inference profile, which is the model's
  # with a prefix such as us. in front. The ID alone does not tell for sure which it is, and AWS adds
  # prefixes, so both get their rights: an ARN that names nothing grants nothing.
  model_statements = flatten([for id in sort(distinct([var.model, var.embedding_model])) : [
    {
      Effect   = "Allow"
      Action   = local.invoke
      Resource = ["arn:aws:bedrock:${local.region}::foundation-model/${id}", "${local.profiles}/${id}"]
    },
    # A profile also needs the model itself in every region it uses. Only through the profile.
    {
      Effect    = "Allow"
      Action    = local.invoke
      Resource  = [for region in local.allowed_regions : "arn:aws:bedrock:${region}::foundation-model/${replace(id, "/^[^.]*[.]/", "")}"]
      Condition = { StringEquals = { "bedrock:InferenceProfileArn" = "${local.profiles}/${id}" } }
    },
  ]])

  # All the app may do.
  statements = concat([
    {
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue"]
      Resource = [module.postgres.secret_arn]
    },
    {
      Effect   = "Allow"
      Action   = ["s3:ListBucket"]
      Resource = [module.documents.arn]
    },
    {
      Effect   = "Allow"
      Action   = ["s3:GetObject"]
      Resource = ["${module.documents.arn}/*"]
    },
  ], local.model_statements)
}

module "documents" {
  source = "../../modules/object-store"

  context = var.context
  name    = "${var.name}-documents"
}

# Holds the search index. It can be made again from the documents, so it has the shortest backups
# and no standby.
module "postgres" {
  source = "../../modules/postgres"

  context                  = var.context
  name                     = var.name
  size                     = var.size
  backup_days              = 7
  high_availability        = false
  client_security_group_id = module.service.security_group_id

  # For a removal: it stops at the database's protection, and only after the database is the bucket
  # touched. Terraform takes a bucket's versioning and protection off before it tries to delete the
  # bucket, which S3 refuses while it holds documents.
  depends_on = [module.documents]
}

module "service" {
  source = "../../modules/container-service"

  context     = var.context
  name        = var.name
  image       = var.image
  port        = var.port
  health_path = var.health_path
  size        = var.size
  variables   = local.variables
  statements  = local.statements

  certificate_arn = var.certificate_arn
  hostname        = var.hostname
  client_cidrs    = var.client_cidrs
}

module "ingest_policy_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = "${var.name}-ingest-documents"
  max_length = 128
}

# Reads, adds, replaces and deletes documents, with no right over the bucket or over old versions. One policy
# for this use alone: a role that two uses name has two, and keeps the other when one goes.
resource "aws_iam_policy" "ingest" {
  name        = module.ingest_policy_name.value
  description = "What ingest_identities of ${var.name} may do."
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation", "s3:ListBucket", "s3:ListBucketMultipartUploads"]
        Resource = [module.documents.arn]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:AbortMultipartUpload", "s3:DeleteObject", "s3:GetObject", "s3:ListMultipartUploadParts", "s3:PutObject"]
        Resource = ["${module.documents.arn}/*"]
      },
    ]
  })
}

# A role is named by the last part of its ARN. variables.tf refuses paths, so it is the role meant.
resource "aws_iam_role_policy_attachment" "ingest" {
  for_each = toset(var.ingest_identities)

  role       = element(split("/", each.value), 1)
  policy_arn = aws_iam_policy.ingest.arn

  # The app's own role may be named. It then has to be there first, and to lose this before it goes.
  depends_on = [module.service]
}
