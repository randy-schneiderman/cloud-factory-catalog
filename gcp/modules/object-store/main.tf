module "bucket_name" {
  source = "../names"
  # Bucket names are shared by everyone, so each carries a hash of its project ID. It is part of
  # the full name, so a cut name still differs between projects.
  pattern    = "${var.context.naming.pattern}-${substr(sha256(var.context.boundary.cloud_id), 0, 6)}"
  name       = var.name
  max_length = 63
}

resource "google_project_service" "this" {
  project            = var.context.boundary.cloud_id
  service            = "storage.googleapis.com"
  disable_on_destroy = false
}

# Labels come from the provider's default_labels, which the factory sets.
resource "google_storage_bucket" "this" {
  project  = var.context.boundary.cloud_id
  name     = module.bucket_name.value
  location = var.context.boundary.region

  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  versioning {
    enabled = true
  }

  soft_delete_policy {
    retention_duration_seconds = 30 * 24 * 60 * 60
  }

  lifecycle_rule {
    action {
      type = "AbortIncompleteMultipartUpload"
    }
    condition {
      age        = 7
      with_state = "ANY"
    }
  }

  # Old versions only. Soft delete then keeps them 30 days more.
  lifecycle_rule {
    action {
      type = "Delete"
    }
    condition {
      days_since_noncurrent_time = 30
      with_state                 = "ARCHIVED"
    }
  }

  dynamic "lifecycle_rule" {
    for_each = var.archive_after_days == null ? [] : [var.archive_after_days]

    content {
      action {
        type          = "SetStorageClass"
        storage_class = "ARCHIVE"
      }
      condition {
        age        = lifecycle_rule.value
        with_state = "LIVE"
      }
    }
  }

  dynamic "lifecycle_rule" {
    for_each = var.expire_after_days == null ? [] : [var.expire_after_days]

    content {
      action {
        type = "Delete"
      }
      condition {
        age        = lifecycle_rule.value
        with_state = "LIVE"
      }
    }
  }

  lifecycle {
    precondition {
      condition     = can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", module.bucket_name.value))
      error_message = "The bucket name ${module.bucket_name.value} is not valid: use 3 to 63 lower-case letters, digits and hyphens, starting and ending with a letter or digit. Check name and the company's naming pattern."
    }
  }

  depends_on = [google_project_service.this]
}

# Google gives what is in a new bucket to everyone with roles/viewer on the project, through these
# two "legacy" roles. A binding with no member takes that away. It is the one binding the catalog
# uses: it replaces whoever else holds these two roles, and the factory grants neither.
resource "google_storage_bucket_iam_binding" "no_legacy_readers" {
  for_each = toset(["roles/storage.legacyBucketReader", "roles/storage.legacyObjectReader"])

  bucket  = google_storage_bucket.this.name
  role    = each.value
  members = []
}
