module "bucket_name" {
  source     = "../names"
  pattern    = var.context.naming.pattern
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

  dynamic "lifecycle_rule" {
    for_each = var.archive_after_days == null ? [] : [var.archive_after_days]

    content {
      action {
        type          = "SetStorageClass"
        storage_class = "ARCHIVE"
      }
      condition {
        age = lifecycle_rule.value
      }
    }
  }

  depends_on = [google_project_service.this]
}
