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

# Google gives what is in a new bucket to everyone with roles/viewer on the project, through these
# two "legacy" roles. State can hold secrets, so a binding with no member takes that away. It is the
# one binding the catalog uses: it replaces whoever else holds these two roles, and the factory
# grants neither.
resource "google_storage_bucket_iam_binding" "state_no_legacy_readers" {
  for_each = toset(["roles/storage.legacyBucketReader", "roles/storage.legacyObjectReader"])

  bucket  = google_storage_bucket.state.name
  role    = each.value
  members = []
}

# Objects only: this role can't change or delete the bucket, or who may use it.
resource "google_storage_bucket_iam_member" "state" {
  bucket = google_storage_bucket.state.name
  role   = "roles/storage.objectUser"
  member = local.deploy_member

  # Viewers are off the bucket before any state can be written to it.
  depends_on = [google_storage_bucket_iam_binding.state_no_legacy_readers]
}
