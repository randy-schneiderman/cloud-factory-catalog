# The team's Terraform state. No lifecycle rule: old versions stay until someone deletes them, and
# soft delete then keeps them 30 days more.
resource "google_storage_bucket" "state" {
  project  = local.project
  name     = var.state_bucket
  location = var.boundary.region

  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  versioning {
    enabled = true
  }

  soft_delete_policy {
    retention_duration_seconds = 30 * 24 * 60 * 60
  }

  lifecycle {
    prevent_destroy = true
  }

  depends_on = [google_project_service.this]
}

# Objects only: this role can't change or delete the bucket, or who may use it.
resource "google_storage_bucket_iam_member" "state" {
  bucket = google_storage_bucket.state.name
  role   = "roles/storage.objectUser"
  member = local.deploy_member
}
