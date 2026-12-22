# Bucket names are unique across all of AWS and lower case. The account ID keeps this one apart
# from the buckets of others whose names follow the same pattern.
module "name" {
  source = "../names"

  pattern    = lower(replace(var.context.naming.pattern, "_", "-"))
  name       = lower("${var.name}-${var.context.boundary.cloud_id}")
  max_length = 63
}

locals {
  # Built from the name, so that it is known before the bucket exists.
  arn = "arn:aws:s3:::${module.name.value}"
}

resource "aws_s3_bucket" "this" {
  bucket = module.name.value
}

resource "aws_s3_bucket_versioning" "this" {
  bucket = aws_s3_bucket.this.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket = aws_s3_bucket.this.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_policy" "this" {
  bucket = aws_s3_bucket.this.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyPlainHttp"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [local.arn, "${local.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })

  # S3 refuses two changes of a bucket's access settings at the same time.
  depends_on = [aws_s3_bucket_public_access_block.this]
}

# A bucket has one lifecycle configuration. With archive_after_days null there is none here.
resource "aws_s3_bucket_lifecycle_configuration" "this" {
  count = var.archive_after_days == null ? 0 : 1

  bucket = aws_s3_bucket.this.id

  rule {
    id     = "archive"
    status = "Enabled"

    filter {}

    transition {
      days          = var.archive_after_days
      storage_class = "GLACIER_IR"
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}
