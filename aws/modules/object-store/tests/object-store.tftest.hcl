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

# Every protection is on this bucket, not on another one.
# First in the file: a later run would keep the bucket, and its ID, that an earlier one created.
run "protects_its_own_bucket" {
  override_resource {
    target = aws_s3_bucket.this
    values = { id = "the-bucket-under-test" }
  }

  assert {
    condition     = aws_s3_bucket_versioning.this.bucket == "the-bucket-under-test"
    error_message = "versioning is on another bucket"
  }

  assert {
    condition     = aws_s3_bucket_server_side_encryption_configuration.this.bucket == "the-bucket-under-test"
    error_message = "encryption is on another bucket"
  }

  assert {
    condition     = aws_s3_bucket_public_access_block.this.bucket == "the-bucket-under-test"
    error_message = "the public access block is on another bucket"
  }

  assert {
    condition     = aws_s3_bucket_policy.this.bucket == "the-bucket-under-test"
    error_message = "the policy is on another bucket"
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this.bucket == "the-bucket-under-test"
    error_message = "the lifecycle rules are on another bucket"
  }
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

# A removal that S3 refuses, because the bucket holds something, has taken the bucket's settings off by
# then. This one stays on.
run "public_access_block_outlives_a_refused_removal" {
  command = plan

  assert {
    condition     = aws_s3_bucket_public_access_block.this.skip_destroy == true
    error_message = "removing the item must not take the public access block off"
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

# With neither input: unfinished uploads and old versions are cleared up, current objects stay.
run "lifecycle_by_default" {
  assert {
    condition     = [for r in aws_s3_bucket_lifecycle_configuration.this.rule : r.status] == ["Enabled"]
    error_message = "one rule, and it is on"
  }

  assert {
    condition     = [for a in aws_s3_bucket_lifecycle_configuration.this.rule[0].abort_incomplete_multipart_upload : a.days_after_initiation] == [7]
    error_message = "unfinished uploads stop after 7 days"
  }

  assert {
    condition     = [for n in aws_s3_bucket_lifecycle_configuration.this.rule[0].noncurrent_version_expiration : n.noncurrent_days] == [30]
    error_message = "old versions are deleted after 30 days"
  }

  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.this.rule[0].transition) == 0
    error_message = "nothing is archived unless asked for"
  }

  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.this.rule[0].expiration) == 0
    error_message = "no current object is deleted unless asked for"
  }
}

run "archive" {
  variables {
    archive_after_days = 90
  }

  assert {
    condition     = [for t in aws_s3_bucket_lifecycle_configuration.this.rule[0].transition : [t.days, t.storage_class]] == [[90, "GLACIER_IR"]]
    error_message = "objects move to an archive class after archive_after_days"
  }

  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.this.rule[0].expiration) == 0
    error_message = "archiving deletes nothing"
  }
}

run "expire" {
  variables {
    expire_after_days = 30
  }

  assert {
    condition     = [for e in aws_s3_bucket_lifecycle_configuration.this.rule[0].expiration : e.days] == [30]
    error_message = "current objects are deleted after expire_after_days"
  }

  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.this.rule[0].transition) == 0
    error_message = "expiry archives nothing"
  }

  assert {
    condition     = [for n in aws_s3_bucket_lifecycle_configuration.this.rule[0].noncurrent_version_expiration : n.noncurrent_days] == [30]
    error_message = "old versions are still deleted after 30 days"
  }
}

run "archive_then_expire" {
  variables {
    archive_after_days = 90
    expire_after_days  = 91
  }

  assert {
    condition = (
      [for t in aws_s3_bucket_lifecycle_configuration.this.rule[0].transition : t.days] == [90] &&
      [for e in aws_s3_bucket_lifecycle_configuration.this.rule[0].expiration : e.days] == [91]
    )
    error_message = "both rules apply"
  }
}

run "expire_not_after_archive" {
  command = plan

  variables {
    archive_after_days = 90
    expire_after_days  = 90
  }

  expect_failures = [var.expire_after_days]
}

run "bad_expire_days" {
  command = plan

  variables {
    expire_after_days = 0
  }

  expect_failures = [var.expire_after_days]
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

run "bad_name" {
  command = plan

  variables {
    name = "My_Data."
  }

  expect_failures = [var.name]
}

# A pattern that S3 would refuse.
run "bad_bucket_name" {
  command = plan

  variables {
    context = {
      boundary   = { cloud = "aws", id = "acme-orders-dev", cloud_id = "111122223333", app = "orders", env = "dev", region = "us-east-1" }
      naming     = { pattern = "acme.orders-{resource}" }
      tags       = {}
      network    = null
      guardrails = {}
    }
  }

  expect_failures = [aws_s3_bucket.this]
}
