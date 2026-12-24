# The team's Terraform state. The deploy identity writes it, and so can damage it; old versions keep
# it recoverable, and only FactoryAdmin can remove those or change how long they stay.
locals {
  state_arn = "arn:aws:s3:::${var.state_bucket}"

  # Everything else on this bucket is denied, here and in identity.tf. Terraform deletes its lock
  # file; s3:DeleteObject only hides an object behind a delete marker. Never s3:DeleteObjectVersion.
  state_actions = ["s3:Get*", "s3:List*", "s3:PutObject", "s3:DeleteObject"]
}

resource "aws_s3_bucket" "state" {
  bucket        = var.state_bucket
  force_destroy = false

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

# S3's own keys, not a KMS key: the team could schedule a key in its own account for deletion, and
# all state with it.
resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyPlainHttp"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [local.state_arn, "${local.state_arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
      # The same limits as in identity.tf, for whoever does not carry them: roles AWS services make
      # for themselves, roles the company adds, and requests through an S3 access point, whose ARN
      # is not the bucket's.
      {
        Sid       = "State"
        Effect    = "Deny"
        Principal = "*"
        NotAction = local.state_actions
        Resource  = [local.state_arn, "${local.state_arn}/*"]
        Condition = { ArnNotLike = { "aws:PrincipalArn" = local.admin_role } }
      },
    ]
  })

  # S3 refuses two changes of a bucket's access settings at the same time.
  depends_on = [aws_s3_bucket_public_access_block.state]
}

# By age only. With a number of versions to keep, many quick writes would push the good ones out.
resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    id     = "old-versions"
    status = "Enabled"

    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }

    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }

  depends_on = [aws_s3_bucket_versioning.state]
}
