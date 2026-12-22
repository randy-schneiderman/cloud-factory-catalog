mock_provider "aws" {
  source = "../../mocks"
}

variables {
  context = {
    boundary = {
      cloud    = "aws"
      id       = "acme-orders-dev"
      cloud_id = "111122223333"
      app      = "orders"
      env      = "dev"
      region   = "us-east-1"
    }
    naming     = { pattern = "acme-orders-dev-{resource}" }
    tags       = {}
    network    = null
    guardrails = {}
  }
  name = "data"
}

# Bucket names are unique across all of AWS, so the account ID is part of the name.
run "named" {
  assert {
    condition     = aws_s3_bucket.this.bucket == "acme-orders-dev-data-111122223333" && output.bucket == "acme-orders-dev-data-111122223333"
    error_message = "the bucket is named by the pattern, the name and the account ID"
  }

  assert {
    condition     = output.arn == "arn:aws:s3:::acme-orders-dev-data-111122223333"
    error_message = "the ARN is the bucket's"
  }
}

run "private" {
  assert {
    condition     = aws_s3_bucket_public_access_block.this.block_public_policy && aws_s3_bucket_public_access_block.this.restrict_public_buckets
    error_message = "public"
  }

  assert {
    condition     = aws_s3_bucket_public_access_block.this.block_public_acls && aws_s3_bucket_public_access_block.this.ignore_public_acls
    error_message = "public ACLs"
  }

  assert {
    condition     = aws_s3_bucket.this.force_destroy != true
    error_message = "destroying must not delete the data"
  }
}

run "kept_and_encrypted" {
  assert {
    condition     = aws_s3_bucket_versioning.this.versioning_configuration[0].status == "Enabled"
    error_message = "versioning is off"
  }

  assert {
    condition     = [for r in aws_s3_bucket_server_side_encryption_configuration.this.rule : r.apply_server_side_encryption_by_default[0].sse_algorithm] == ["AES256"]
    error_message = "SSE-S3 is the default encryption"
  }

  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.this) == 0
    error_message = "nothing is archived unless asked for"
  }
}

run "tls_only" {
  # The bucket's ID, which the policy is attached to, is known only once applied.
  assert {
    condition = jsondecode(aws_s3_bucket_policy.this.policy) == {
      Version = "2012-10-17"
      Statement = [{
        Sid       = "DenyPlainHttp"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = ["arn:aws:s3:::acme-orders-dev-data-111122223333", "arn:aws:s3:::acme-orders-dev-data-111122223333/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      }]
    }
    error_message = "every request without TLS must be denied, on the bucket and its objects"
  }
}

run "archive" {
  variables {
    archive_after_days = 90
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this[0].rule[0].status == "Enabled"
    error_message = "the rule must be on"
  }

  assert {
    condition     = [for t in aws_s3_bucket_lifecycle_configuration.this[0].rule[0].transition : [t.days, t.storage_class]] == [[90, "GLACIER_IR"]]
    error_message = "objects move to an archive class after archive_after_days"
  }
}

# Bucket names are at most 63 characters and lower case.
run "long_name" {
  variables {
    context = {
      boundary   = { cloud = "aws", id = "acme-ooooooooooooooooooooooooooooooooooooooooo-dev", cloud_id = "111122223333", app = "orders", env = "dev", region = "us-east-1" }
      naming     = { pattern = "Acme_ooooooooooooooooooooooooooooooooooooooooo-dev-{resource}" }
      tags       = {}
      network    = null
      guardrails = {}
    }
  }

  assert {
    condition     = output.bucket == "acme-ooooooooooooooooooooooooooooooooooooooooo-dev-data-9b6ed4"
    error_message = "cut, hashed and lower case, with no underscore"
  }
}

run "bad_archive_days" {
  command = plan

  variables {
    archive_after_days = 0
  }

  expect_failures = [var.archive_after_days]
}
