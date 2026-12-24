locals {
  account = var.context.boundary.cloud_id
  region  = var.context.boundary.region

  variables = merge(var.variables, {
    SEARCH_ENDPOINT   = aws_bedrockagent_knowledge_base.this.id # an ID, for Retrieve
    DOCUMENTS_STORAGE = module.documents.bucket
    MODEL             = var.model

    # AWS's SDKs read one or the other. ECS sets both itself, by its documentation; this makes sure.
    AWS_REGION         = local.region
    AWS_DEFAULT_REGION = local.region
  })

  # Contract: obey the guardrail's value, whoever enforces it.
  allowed_regions = try(var.context.guardrails.allowed_regions.value, [local.region])
  profiles        = "arn:aws:bedrock:${local.region}:${local.account}:inference-profile"
  invoke          = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
  models          = "arn:aws:bedrock:${local.region}::foundation-model"

  # model holds the ID of a model, or that of a regional inference profile, which is the model's with a
  # prefix such as us. in front. The ID alone does not tell for sure which it is, and AWS adds
  # prefixes, so both get their rights: an ARN that names nothing grants nothing.
  model_statements = [
    {
      Effect   = "Allow"
      Action   = local.invoke
      Resource = ["${local.models}/${var.model}", "${local.profiles}/${var.model}"]
    },
    # A profile also needs the model itself in every region it uses. Only through the profile.
    {
      Effect    = "Allow"
      Action    = local.invoke
      Resource  = [for region in local.allowed_regions : "arn:aws:bedrock:${region}::foundation-model/${replace(var.model, "/^[^.]*[.]/", "")}"]
      Condition = { StringEquals = { "bedrock:InferenceProfileArn" = "${local.profiles}/${var.model}" } }
    },
  ]

  # All the app may do. It gets the pieces of documents from the search, and can't open the files.
  statements = concat([{
    Effect   = "Allow"
    Action   = ["bedrock:Retrieve"]
    Resource = [aws_bedrockagent_knowledge_base.this.arn]
  }], local.model_statements)

  # A knowledge base and its data source take letters, digits, - and _, never two of the last two in a
  # row. The hash keeps names apart that would otherwise become the same.
  plain_name = trim(replace(replace(module.kb_name.value, "/[^0-9A-Za-z_-]+/", "-"), "/[_-]{2,}/", "-"), "_-")
  kb_name    = local.plain_name == module.kb_name.value ? local.plain_name : "${local.plain_name}-${substr(sha256(module.kb_name.value), 0, 6)}"
}

module "documents" {
  source = "../../modules/object-store"

  context = var.context
  name    = "${var.name}-documents"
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

# The search index. It holds nothing that the documents can't make again, so it has no protection.
module "vector_bucket_name" {
  source = "../../modules/names"

  pattern    = lower(replace(var.context.naming.pattern, "/[_.]/", "-"))
  name       = "${var.name}-vectors"
  max_length = 63
}

resource "aws_s3vectors_vector_bucket" "this" {
  vector_bucket_name = module.vector_bucket_name.value

  encryption_configuration = [{ sse_type = "AES256", kms_key_arn = null }]
}

# 1024 numbers, as the default embedding model gives. Vectors of two models can't be compared, so the
# name follows the model: another model makes another, empty index.
resource "aws_s3vectors_index" "this" {
  vector_bucket_name = aws_s3vectors_vector_bucket.this.vector_bucket_name
  index_name         = "documents-${substr(sha256(var.embedding_model), 0, 6)}"
  data_type          = "float32"
  dimension          = 1024
  distance_metric    = "cosine"

  encryption_configuration = [{ sse_type = "AES256", kms_key_arn = null }]

  # Where Bedrock keeps each piece of text and its source: too large to be searched by.
  metadata_configuration {
    non_filterable_metadata_keys = ["AMAZON_BEDROCK_METADATA", "AMAZON_BEDROCK_TEXT"]
  }
}

# The two roles below are written here because their trust is narrower than workload-role's.
module "kb_role_name" {
  source = "../../modules/names"

  # A use's name holds no underscore, so no other use has this role name.
  pattern    = var.context.naming.pattern
  name       = "${var.name}_kb"
  max_length = 64
}

module "sync_role_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = "${var.name}_sync"
  max_length = 64
}

# What Bedrock does for the knowledge base.
resource "aws_iam_role" "knowledge_base" {
  name                 = module.kb_role_name.value
  permissions_boundary = "arn:aws:iam::${local.account}:policy/factory-permissions-boundary"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "bedrock.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        StringEquals = { "aws:SourceAccount" = local.account }
        ArnLike      = { "aws:SourceArn" = "arn:aws:bedrock:${local.region}:${local.account}:knowledge-base/*" }
      }
    }]
  })

  lifecycle {
    precondition {
      condition     = !startswith(lower(module.kb_role_name.value), "factory")
      error_message = "The role would be named ${module.kb_role_name.value}: names starting with factory are kept for the factory's own roles."
    }
  }
}

resource "aws_iam_role_policy" "knowledge_base" {
  name = module.kb_role_name.value
  role = aws_iam_role.knowledge_base.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["bedrock:InvokeModel"]
        Resource = ["${local.models}/${var.embedding_model}"]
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
      {
        Effect   = "Allow"
        Action   = ["s3vectors:DeleteVectors", "s3vectors:GetIndex", "s3vectors:GetVectors", "s3vectors:PutVectors", "s3vectors:QueryVectors"]
        Resource = [aws_s3vectors_index.this.index_arn]
      },
    ]
  })
}

# What starts the indexing.
resource "aws_iam_role" "sync" {
  name                 = module.sync_role_name.value
  permissions_boundary = "arn:aws:iam::${local.account}:policy/factory-permissions-boundary"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "scheduler.amazonaws.com" }
      Action    = "sts:AssumeRole"
      # Scheduler names the schedule's group as the source, not the schedule.
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = local.account
          "aws:SourceArn"     = "arn:aws:scheduler:${local.region}:${local.account}:schedule-group/default"
        }
      }
    }]
  })

  lifecycle {
    precondition {
      condition     = !startswith(lower(module.sync_role_name.value), "factory")
      error_message = "The role would be named ${module.sync_role_name.value}: names starting with factory are kept for the factory's own roles."
    }
  }
}

resource "aws_iam_role_policy" "sync" {
  name = module.sync_role_name.value
  role = aws_iam_role.sync.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["bedrock:StartIngestionJob"]
      Resource = [aws_bedrockagent_knowledge_base.this.arn]
    }]
  })
}

# A new role or right takes a while to work everywhere, and AWS tries the role when it makes what uses
# it. The schedule comes after the knowledge base, so its role has had this wait too. That role's right is
# written only just before the schedule.
resource "time_sleep" "roles" {
  create_duration = "30s"
  triggers        = { knowledge_base = aws_iam_role_policy.knowledge_base.policy }
}

module "kb_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 90
}

resource "aws_bedrockagent_knowledge_base" "this" {
  name     = local.kb_name
  role_arn = aws_iam_role.knowledge_base.arn

  knowledge_base_configuration {
    type = "VECTOR"

    vector_knowledge_base_configuration {
      embedding_model_arn = "${local.models}/${var.embedding_model}"
    }
  }

  storage_configuration {
    type = "S3_VECTORS"

    s3_vectors_configuration {
      index_arn = aws_s3vectors_index.this.index_arn
    }
  }

  depends_on = [time_sleep.roles]
}

# The whole documents bucket, cut into pieces as Bedrock does by default.
resource "aws_bedrockagent_data_source" "documents" {
  name              = local.kb_name
  knowledge_base_id = aws_bedrockagent_knowledge_base.this.id
  # The vectors go with the index. So a removal never waits for Bedrock to delete them one by one,
  # which fails for good if the role is gone first.
  data_deletion_policy = "RETAIN"

  data_source_configuration {
    type = "S3"

    s3_configuration {
      bucket_arn              = module.documents.arn
      bucket_owner_account_id = local.account
    }
  }

  # A data source belongs to one knowledge base. The provider would try to move it to a new one in
  # place, so a replaced knowledge base replaces it too, and it goes first.
  lifecycle {
    replace_triggered_by = [aws_bedrockagent_knowledge_base.this.id]
  }
}

module "schedule_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = "${var.name}-sync"
  max_length = 64
}

# Nothing indexes a new document by itself. Each run takes what is new, changed or removed since the
# last one. AWS takes one start per 10 seconds in a region, so two uses made in one run would throttle each
# other every hour: a failed start is tried again, up to 5 times in half an hour, then left to the next
# hour. Which errors Scheduler tries again is not proven live.
resource "aws_scheduler_schedule" "sync" {
  name                = module.schedule_name.value
  description         = "Indexes the documents of ${var.name}."
  schedule_expression = "rate(1 hour)"

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = "arn:aws:scheduler:::aws-sdk:bedrockagent:startIngestionJob"
    role_arn = aws_iam_role.sync.arn
    input = jsonencode({
      KnowledgeBaseId = aws_bedrockagent_knowledge_base.this.id
      DataSourceId    = aws_bedrockagent_data_source.documents.data_source_id
    })

    retry_policy {
      maximum_retry_attempts       = 5
      maximum_event_age_in_seconds = 1800
    }
  }

  depends_on = [aws_iam_role_policy.sync]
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
