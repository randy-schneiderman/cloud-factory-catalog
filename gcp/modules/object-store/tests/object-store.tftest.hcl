mock_provider "google" {
  source = "../../mocks"
}

variables {
  context = {
    boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east1" }
    naming   = { pattern = "acme-orders-dev-{resource}" }
    tags     = { app = "orders" }
  }
  name = "docs"
}

run "private_bucket" {
  command = plan

  assert {
    condition     = google_storage_bucket.this.name == "acme-orders-dev-docs" && google_storage_bucket.this.project == "acme-orders-dev"
    error_message = "the bucket must be named by the pattern, in the boundary's project"
  }

  assert {
    condition     = google_storage_bucket.this.location == "us-east1"
    error_message = "the bucket must be in the boundary's region"
  }

  assert {
    condition     = google_storage_bucket.this.public_access_prevention == "enforced"
    error_message = "public access prevention must be enforced"
  }

  assert {
    condition     = google_storage_bucket.this.uniform_bucket_level_access == true
    error_message = "access must be uniform"
  }

  assert {
    condition     = google_storage_bucket.this.versioning[0].enabled == true
    error_message = "old versions must be kept"
  }

  assert {
    condition     = google_storage_bucket.this.soft_delete_policy[0].retention_duration_seconds == 2592000
    error_message = "deleted objects must be kept 30 days"
  }

  assert {
    condition     = google_storage_bucket.this.force_destroy == false
    error_message = "a bucket with objects must not be destroyed"
  }

  assert {
    condition     = length(google_storage_bucket.this.lifecycle_rule) == 0
    error_message = "nothing is archived unless asked for"
  }

  assert {
    condition     = google_project_service.this.service == "storage.googleapis.com" && google_project_service.this.disable_on_destroy == false
    error_message = "the storage API must be enabled, and left on at destroy"
  }

  assert {
    condition     = output.bucket == "acme-orders-dev-docs" && output.url == "gs://acme-orders-dev-docs"
    error_message = "the outputs must be the bucket's name and URL"
  }
}

run "archive" {
  command = plan

  variables {
    archive_after_days = 90
  }

  assert {
    condition = (
      length(google_storage_bucket.this.lifecycle_rule) == 1
      && one(google_storage_bucket.this.lifecycle_rule[0].action).type == "SetStorageClass"
      && one(google_storage_bucket.this.lifecycle_rule[0].action).storage_class == "ARCHIVE"
      && one(google_storage_bucket.this.lifecycle_rule[0].condition).age == 90
    )
    error_message = "objects must move to ARCHIVE after the given days"
  }
}

# A bucket name is at most 63 characters.
run "long_name" {
  command = plan

  variables {
    name = "landing-files-of-the-orders-team-kept-for-a-very-long-time"
  }

  assert {
    condition     = length(output.bucket) <= 63 && can(regex("^acme-orders-dev-landing-files-of-the-orders-team-kept-[a-z0-9-]*[0-9a-f]{6}$", output.bucket))
    error_message = "a long bucket name must be cut to 63 characters and end in the hash"
  }
}

run "no_days" {
  command = plan

  variables {
    archive_after_days = 0
  }

  expect_failures = [var.archive_after_days]
}
