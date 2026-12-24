# What each part looks like is tested in its own module. Here: how they are joined, and what the app
# and those who bring documents may do. Runs share a state, and an override only counts when a
# resource is made. So a run with overrides of its own has a state_key.
mock_provider "aws" {
  source = "../../mocks"
}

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

  override_module {
    target = module.postgres
    outputs = {
      host       = "db.example.internal"
      database   = "app"
      user       = "app_user"
      secret_arn = "arn:aws:secretsmanager:us-east-1:222233334444:secret:rds!db-one"
    }
  }

  variables {
    variables = { LOG_LEVEL = "info" }
  }

  assert {
    condition = local.variables == {
      LOG_LEVEL          = "info"
      DATABASE_HOST      = "db.example.internal"
      DATABASE_NAME      = "app"
      DATABASE_USER      = "app_user"
      DATABASE_AUTH      = "secret"
      DATABASE_SECRET    = "arn:aws:secretsmanager:us-east-1:222233334444:secret:rds!db-one"
      SEARCH_ENDPOINT    = "db.example.internal"
      DOCUMENTS_STORAGE  = "acme-orders-dev-docs-documents-222233334444"
      MODEL              = "example.model-1:0"
      EMBEDDING_MODEL    = "amazon.titan-embed-text-v2:0"
      AWS_REGION         = "us-east-1"
      AWS_DEFAULT_REGION = "us-east-1"
    }
    error_message = "the app must be told where its database, documents and models are, and never the password"
  }

  # The whole list: one more action or resource fails.
  assert {
    condition = jsonencode(local.statements) == jsonencode([
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = ["arn:aws:secretsmanager:us-east-1:222233334444:secret:rds!db-one"]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = ["arn:aws:s3:::acme-orders-dev-docs-documents-222233334444"]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = ["arn:aws:s3:::acme-orders-dev-docs-documents-222233334444/*"]
      },
      {
        Effect = "Allow"
        Action = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
        Resource = [
          "arn:aws:bedrock:us-east-1::foundation-model/amazon.titan-embed-text-v2:0",
          "arn:aws:bedrock:us-east-1:222233334444:inference-profile/amazon.titan-embed-text-v2:0",
        ]
      },
      {
        Effect = "Allow"
        Action = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
        Resource = [
          "arn:aws:bedrock:us-east-1::foundation-model/titan-embed-text-v2:0",
          "arn:aws:bedrock:us-west-2::foundation-model/titan-embed-text-v2:0",
        ]
        Condition = { StringEquals = { "bedrock:InferenceProfileArn" = "arn:aws:bedrock:us-east-1:222233334444:inference-profile/amazon.titan-embed-text-v2:0" } }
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
    error_message = "the app reads its secret and its documents, calls the two models named, and does nothing else"
  }
}

run "regional_profile" {
  command = plan

  variables {
    model           = "us.example.model-1:0"
    embedding_model = "us.example.model-1:0"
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
    target = module.postgres.aws_db_instance.this
    values = {
      address = "db.example.internal"
      master_user_secret = [{
        kms_key_id    = "arn:aws:kms:eu-west-1:222233334444:key/0a1b2c3d-0000-0000-0000-000000000000"
        secret_arn    = "arn:aws:secretsmanager:eu-west-1:222233334444:secret:rds!db-one"
        secret_status = "active"
      }]
    }
  }

  variables {
    name              = "one"
    image             = "registry.example.com/docs:2"
    model             = "eu.example.model-2:0"
    embedding_model   = "example.embedding-3"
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
