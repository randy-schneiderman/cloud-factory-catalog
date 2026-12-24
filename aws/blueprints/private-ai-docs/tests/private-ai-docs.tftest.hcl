# What each part looks like is tested in its own module. Here: how they are joined, and what the app
# and those who bring documents may do. Runs share a state, and an override only counts when a
# resource is made. So a run with overrides of its own has a state_key.
mock_provider "aws" {
  source = "../../mocks"
}

mock_provider "time" {}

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
    naming  = { pattern = "acme-orders-dev-{resource}" }
    tags    = {}
    network = { id = "vpc-0a1b2c3d4e5f60718", subnets = ["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"] }
    guardrails = {
      allowed_regions = { value = ["us-east-1", "us-west-2"], enforced_by = "cloud" }
      public_ip       = { value = "denied", enforced_by = "cloud" }
    }
  }
  image = "registry.example.com/docs:1"
  model = "example.model-1:0"
}

run "app_is_told" {
  state_key = "app_is_told"

  override_resource {
    target = aws_bedrockagent_knowledge_base.this
    values = {
      id  = "KB00000001"
      arn = "arn:aws:bedrock:us-east-1:222233334444:knowledge-base/KB00000001"
    }
  }

  variables {
    variables = { LOG_LEVEL = "info" }
  }

  assert {
    condition = local.variables == {
      LOG_LEVEL          = "info"
      SEARCH_ENDPOINT    = "KB00000001"
      DOCUMENTS_STORAGE  = "acme-orders-dev-docs-documents-222233334444"
      MODEL              = "example.model-1:0"
      AWS_REGION         = "us-east-1"
      AWS_DEFAULT_REGION = "us-east-1"
    }
    error_message = "the app must be told its knowledge base, documents and model"
  }

  # The whole list: one more action or resource fails.
  assert {
    condition = jsonencode(local.statements) == jsonencode([
      {
        Effect   = "Allow"
        Action   = ["bedrock:Retrieve"]
        Resource = ["arn:aws:bedrock:us-east-1:222233334444:knowledge-base/KB00000001"]
      },
      {
        Effect = "Allow"
        Action = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
        Resource = [
          "arn:aws:bedrock:us-east-1::foundation-model/example.model-1:0",
          "arn:aws:bedrock:us-east-1:222233334444:inference-profile/example.model-1:0",
        ]
      },
      {
        Effect = "Allow"
        Action = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
        Resource = [
          "arn:aws:bedrock:us-east-1::foundation-model/model-1:0",
          "arn:aws:bedrock:us-west-2::foundation-model/model-1:0",
        ]
        Condition = { StringEquals = { "bedrock:InferenceProfileArn" = "arn:aws:bedrock:us-east-1:222233334444:inference-profile/example.model-1:0" } }
      },
    ])
    error_message = "the app searches this knowledge base, calls the model named, and does nothing else"
  }
}

run "regional_profile" {
  command = plan

  variables {
    model = "us.example.model-1:0"
  }

  assert {
    condition = jsonencode(local.model_statements) == jsonencode([
      {
        Effect = "Allow"
        Action = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
        Resource = [
          "arn:aws:bedrock:us-east-1::foundation-model/us.example.model-1:0",
          "arn:aws:bedrock:us-east-1:222233334444:inference-profile/us.example.model-1:0",
        ]
      },
      {
        Effect = "Allow"
        Action = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
        Resource = [
          "arn:aws:bedrock:us-east-1::foundation-model/example.model-1:0",
          "arn:aws:bedrock:us-west-2::foundation-model/example.model-1:0",
        ]
        Condition = { StringEquals = { "bedrock:InferenceProfileArn" = "arn:aws:bedrock:us-east-1:222233334444:inference-profile/us.example.model-1:0" } }
      },
    ])
    error_message = "a profile may be called, and its model only through it, in the allowed regions"
  }
}

run "index" {
  state_key = "index"

  assert {
    condition     = aws_s3vectors_index.this.dimension == 1024 && aws_s3vectors_index.this.data_type == "float32" && aws_s3vectors_index.this.distance_metric == "cosine"
    error_message = "the index takes the default embedding model's 1024 numbers"
  }

  # Bedrock keeps each piece of text in a vector's metadata, far more than filterable metadata takes.
  assert {
    condition     = aws_s3vectors_index.this.metadata_configuration[0].non_filterable_metadata_keys == toset(["AMAZON_BEDROCK_METADATA", "AMAZON_BEDROCK_TEXT"])
    error_message = "the text of a piece must not be filterable metadata"
  }

  assert {
    condition     = aws_s3vectors_vector_bucket.this.encryption_configuration[0].sse_type == "AES256" && aws_s3vectors_index.this.encryption_configuration[0].sse_type == "AES256"
    error_message = "the index is encrypted"
  }

  assert {
    condition     = aws_s3vectors_vector_bucket.this.vector_bucket_name == "acme-orders-dev-docs-vectors" && aws_s3vectors_index.this.vector_bucket_name == "acme-orders-dev-docs-vectors"
    error_message = "a vector bucket of this use"
  }

  # A name for each embedding model: another model makes another index, never one with vectors of two.
  assert {
    condition     = aws_s3vectors_index.this.index_name == "documents-${substr(sha256("amazon.titan-embed-text-v2:0"), 0, 6)}"
    error_message = "the index's name follows the embedding model"
  }
}

run "knowledge_base" {
  state_key = "knowledge_base"

  override_resource {
    target = aws_bedrockagent_knowledge_base.this
    values = {
      id  = "KB00000001"
      arn = "arn:aws:bedrock:us-east-1:222233334444:knowledge-base/KB00000001"
    }
  }

  override_resource {
    target = aws_s3vectors_index.this
    values = { index_arn = "arn:aws:s3vectors:us-east-1:222233334444:bucket/b/index/i" }
  }

  override_resource {
    target = aws_iam_role.knowledge_base
    values = { arn = "arn:aws:iam::222233334444:role/kb" }
  }

  override_resource {
    target = aws_iam_role.sync
    values = { arn = "arn:aws:iam::222233334444:role/sync" }
  }

  override_resource {
    target = aws_bedrockagent_data_source.documents
    values = { data_source_id = "DS00000001" }
  }

  assert {
    condition = jsonencode(jsondecode(aws_iam_role.knowledge_base.assume_role_policy).Statement) == jsonencode([{
      Action = "sts:AssumeRole"
      Condition = {
        ArnLike      = { "aws:SourceArn" = "arn:aws:bedrock:us-east-1:222233334444:knowledge-base/*" }
        StringEquals = { "aws:SourceAccount" = "222233334444" }
      }
      Effect    = "Allow"
      Principal = { Service = "bedrock.amazonaws.com" }
    }])
    error_message = "only this account's knowledge bases take the role"
  }

  assert {
    condition = jsonencode(jsondecode(aws_iam_role_policy.knowledge_base.policy).Statement) == jsonencode([
      {
        Action   = ["bedrock:InvokeModel"]
        Effect   = "Allow"
        Resource = ["arn:aws:bedrock:us-east-1::foundation-model/amazon.titan-embed-text-v2:0"]
      },
      {
        Action   = ["s3:ListBucket"]
        Effect   = "Allow"
        Resource = ["arn:aws:s3:::acme-orders-dev-docs-documents-222233334444"]
      },
      {
        Action   = ["s3:GetObject"]
        Effect   = "Allow"
        Resource = ["arn:aws:s3:::acme-orders-dev-docs-documents-222233334444/*"]
      },
      {
        Action   = ["s3vectors:DeleteVectors", "s3vectors:GetIndex", "s3vectors:GetVectors", "s3vectors:PutVectors", "s3vectors:QueryVectors"]
        Effect   = "Allow"
        Resource = ["arn:aws:s3vectors:us-east-1:222233334444:bucket/b/index/i"]
      },
    ])
    error_message = "the knowledge base reads this bucket, uses this index, calls the embedding model, and nothing else"
  }

  assert {
    condition     = aws_iam_role.knowledge_base.permissions_boundary == "arn:aws:iam::222233334444:policy/factory-permissions-boundary" && aws_iam_role.sync.permissions_boundary == "arn:aws:iam::222233334444:policy/factory-permissions-boundary" && aws_iam_role.knowledge_base.name == "acme-orders-dev-docs_kb" && aws_iam_role.sync.name == "acme-orders-dev-docs_sync"
    error_message = "both roles carry the permissions boundary and the name of this use"
  }

  assert {
    condition     = aws_bedrockagent_knowledge_base.this.role_arn == "arn:aws:iam::222233334444:role/kb" && aws_bedrockagent_knowledge_base.this.name == "acme-orders-dev-docs"
    error_message = "the knowledge base runs as its own role"
  }

  assert {
    condition     = aws_bedrockagent_knowledge_base.this.knowledge_base_configuration[0].vector_knowledge_base_configuration[0].embedding_model_arn == "arn:aws:bedrock:us-east-1::foundation-model/amazon.titan-embed-text-v2:0" && aws_bedrockagent_knowledge_base.this.storage_configuration[0].type == "S3_VECTORS" && aws_bedrockagent_knowledge_base.this.storage_configuration[0].s3_vectors_configuration[0].index_arn == "arn:aws:s3vectors:us-east-1:222233334444:bucket/b/index/i"
    error_message = "the knowledge base embeds with the model named and keeps its vectors in this index"
  }

  # RETAIN: the index goes with the knowledge base anyway, and a removal can't get stuck on it.
  assert {
    condition     = aws_bedrockagent_data_source.documents.knowledge_base_id == "KB00000001" && aws_bedrockagent_data_source.documents.data_source_configuration[0].s3_configuration[0].bucket_arn == "arn:aws:s3:::acme-orders-dev-docs-documents-222233334444" && aws_bedrockagent_data_source.documents.data_deletion_policy == "RETAIN"
    error_message = "the knowledge base reads the documents bucket"
  }

  assert {
    condition = jsonencode(jsondecode(aws_iam_role.sync.assume_role_policy).Statement) == jsonencode([{
      Action = "sts:AssumeRole"
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = "222233334444"
          "aws:SourceArn"     = "arn:aws:scheduler:us-east-1:222233334444:schedule-group/default"
        }
      }
      Effect    = "Allow"
      Principal = { Service = "scheduler.amazonaws.com" }
    }])
    error_message = "only this account's schedules take the role"
  }

  assert {
    condition = jsonencode(jsondecode(aws_iam_role_policy.sync.policy).Statement) == jsonencode([{
      Action   = ["bedrock:StartIngestionJob"]
      Effect   = "Allow"
      Resource = ["arn:aws:bedrock:us-east-1:222233334444:knowledge-base/KB00000001"]
    }])
    error_message = "the schedule may start indexing and nothing else"
  }

  assert {
    condition     = aws_scheduler_schedule.sync.schedule_expression == "rate(1 hour)" && aws_scheduler_schedule.sync.target[0].arn == "arn:aws:scheduler:::aws-sdk:bedrockagent:startIngestionJob" && aws_scheduler_schedule.sync.target[0].role_arn == "arn:aws:iam::222233334444:role/sync" && aws_scheduler_schedule.sync.target[0].input == jsonencode({ DataSourceId = "DS00000001", KnowledgeBaseId = "KB00000001" }) && aws_scheduler_schedule.sync.target[0].input == jsonencode({ DataSourceId = "DS00000001", KnowledgeBaseId = "KB00000001" })
    error_message = "every hour the documents are indexed"
  }

  # AWS takes one start per 10 seconds in a region, so two uses made in one run can throttle each other.
  assert {
    condition     = aws_scheduler_schedule.sync.target[0].retry_policy[0].maximum_retry_attempts == 5 && aws_scheduler_schedule.sync.target[0].retry_policy[0].maximum_event_age_in_seconds == 1800
    error_message = "a failed start is tried again, up to 5 times in half an hour"
  }
}

run "nobody_by_default" {
  command = plan

  assert {
    condition     = length(aws_iam_role_policy_attachment.ingest) == 0
    error_message = "by default no other role reaches the documents"
  }

  assert {
    condition     = output.documents_storage == "acme-orders-dev-docs-documents-222233334444"
    error_message = "the output names the documents bucket"
  }
}

run "ingest" {
  command = plan

  variables {
    # The same one twice is one grant.
    ingest_identities = [
      "arn:aws:iam::222233334444:role/acme-sync",
      "arn:aws:iam::222233334444:role/acme-sync",
      "arn:aws:iam::222233334444:role/acme-web",
    ]
  }

  assert {
    condition = jsonencode(jsondecode(aws_iam_policy.ingest.policy).Statement) == jsonencode([
      {
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation", "s3:ListBucket", "s3:ListBucketMultipartUploads"]
        Resource = ["arn:aws:s3:::acme-orders-dev-docs-documents-222233334444"]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:AbortMultipartUpload", "s3:DeleteObject", "s3:GetObject", "s3:ListMultipartUploadParts", "s3:PutObject"]
        Resource = ["arn:aws:s3:::acme-orders-dev-docs-documents-222233334444/*"]
      },
    ])
    error_message = "those named change documents in this bucket, never old versions or the bucket itself"
  }

  assert {
    condition     = sort([for grant in aws_iam_role_policy_attachment.ingest : grant.role]) == tolist(["acme-sync", "acme-web"])
    error_message = "each role named gets the policy once"
  }

  # A policy of its own for each use, so that one use's grant never takes away another's.
  assert {
    condition     = aws_iam_policy.ingest.name == "acme-orders-dev-docs-ingest-documents"
    error_message = "the policy carries the name of this use"
  }
}

run "ingest_policy_attached" {
  state_key = "ingest_policy_attached"

  override_resource {
    target = aws_iam_policy.ingest
    values = { arn = "arn:aws:iam::222233334444:policy/ingest-one" }
  }

  variables {
    ingest_identities = ["arn:aws:iam::222233334444:role/acme-sync"]
  }

  assert {
    condition     = [for grant in aws_iam_role_policy_attachment.ingest : grant.policy_arn] == ["arn:aws:iam::222233334444:policy/ingest-one"]
    error_message = "the role gets this policy and no other"
  }
}

run "outputs" {
  state_key = "outputs"

  override_module {
    target = module.service
    outputs = {
      url               = "https://docs.acme.example"
      role_arn          = "arn:aws:iam::222233334444:role/task"
      security_group_id = "sg-0c11e47000000000a"
    }
  }

  assert {
    condition     = output.url == "https://docs.acme.example" && output.service_identity == "arn:aws:iam::222233334444:role/task"
    error_message = "the address and the identity of the app"
  }
}

# Every setting differs from its default, so that wiring.yaml sees one that is dropped or swapped.
run "settings_arrive" {
  state_key = "settings_arrive"

  override_resource {
    target = module.service.aws_security_group.this
    values = { id = "sg-0c11e47000000000a" }
  }

  override_resource {
    target = module.service.aws_security_group.load_balancer
    values = { id = "sg-01b00000000000000" }
  }

  override_resource {
    target = aws_bedrockagent_knowledge_base.this
    values = {
      id  = "KB00000002"
      arn = "arn:aws:bedrock:eu-west-1:222233334444:knowledge-base/KB00000002"
    }
  }

  variables {
    name              = "one"
    image             = "registry.example.com/docs:2"
    model             = "eu.example.model-2:0"
    embedding_model   = "cohere.embed-english-v3"
    ingest_identities = ["arn:aws:iam::222233334444:role/acme-sync"]
    port              = 3000
    health_path       = "/up"
    variables         = { LOG_LEVEL = "debug" }
    size              = "large"
    certificate_arn   = "arn:aws:acm:eu-west-1:222233334444:certificate/0a1b2c3d-0000-0000-0000-000000000000"
    hostname          = "docs.acme.example"
    client_cidrs      = ["10.20.0.0/16"]
    context = {
      boundary = {
        cloud    = "aws"
        id       = "acme-orders-dev"
        cloud_id = "222233334444"
        app      = "orders"
        env      = "dev"
        region   = "eu-west-1"
      }
      naming     = { pattern = "acme-orders-dev-{resource}" }
      tags       = {}
      network    = { id = "vpc-0a1b2c3d4e5f60718", subnets = ["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"] }
      guardrails = { allowed_regions = { value = ["eu-west-1"], enforced_by = "cloud" } }
    }
  }

  assert {
    condition     = aws_bedrockagent_knowledge_base.this.knowledge_base_configuration[0].vector_knowledge_base_configuration[0].embedding_model_arn == "arn:aws:bedrock:eu-west-1::foundation-model/cohere.embed-english-v3" && aws_s3vectors_index.this.index_name == "documents-${substr(sha256("cohere.embed-english-v3"), 0, 6)}" && aws_s3vectors_vector_bucket.this.vector_bucket_name == "acme-orders-dev-one-vectors" && aws_bedrockagent_knowledge_base.this.name == "acme-orders-dev-one"
    error_message = "the name, region and embedding model reach the index and the knowledge base"
  }

  assert {
    condition     = jsondecode(aws_iam_role_policy.knowledge_base.policy).Statement[0].Resource == ["arn:aws:bedrock:eu-west-1::foundation-model/cohere.embed-english-v3"]
    error_message = "the knowledge base calls the embedding model named"
  }
}

# A name RDS or a bucket would take, but Bedrock would not.
run "name_with_two_hyphens" {
  command = plan

  variables {
    name = "a--b"
  }

  assert {
    condition     = aws_bedrockagent_knowledge_base.this.name == "acme-orders-dev-a-b-${substr(sha256("acme-orders-dev-a--b"), 0, 6)}"
    error_message = "a knowledge base's name takes no two separators in a row"
  }
}

run "refuses_what_every_item_sets" {
  command = plan

  variables {
    variables = { MODEL = "x" }
  }

  expect_failures = [var.variables]
}

run "refuses_another_region" {
  command = plan

  variables {
    variables = { AWS_REGION = "eu-west-1" }
  }

  expect_failures = [var.variables]
}

run "refuses_a_global_profile" {
  command = plan

  variables {
    model = "global.example.model-1:0"
  }

  expect_failures = [var.model]
}

run "refuses_an_embedding_profile" {
  command = plan

  variables {
    embedding_model = "eu.cohere.embed-v4:0"
  }

  expect_failures = [var.embedding_model]
}

run "refuses_every_model" {
  command = plan

  variables {
    embedding_model = "*"
  }

  expect_failures = [var.embedding_model]
}

run "refuses_the_pipelines_role" {
  command = plan

  variables {
    ingest_identities = ["arn:aws:iam::222233334444:role/factory-deploy"]
  }

  expect_failures = [var.ingest_identities]
}

run "refuses_another_account" {
  command = plan

  variables {
    ingest_identities = ["arn:aws:iam::111122223333:role/sync"]
  }

  expect_failures = [var.ingest_identities]
}

# Both give 1536 numbers unless told otherwise, and the index takes 1024.
run "embedding_model_of_another_size_titan_v1" {
  command = plan

  variables {
    embedding_model = "amazon.titan-embed-text-v1"
  }

  expect_failures = [var.embedding_model]
}

run "embedding_model_of_another_size_cohere_v4" {
  command = plan

  variables {
    embedding_model = "cohere.embed-v4:0"
  }

  expect_failures = [var.embedding_model]
}
