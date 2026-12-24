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
    condition     = google_storage_bucket.this.name == "acme-orders-dev-docs-6c353f" && google_storage_bucket.this.project == "acme-orders-dev"
    error_message = "the bucket must be named by the pattern and the project's hash, in the boundary's project"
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
    condition     = google_project_service.this.service == "storage.googleapis.com" && google_project_service.this.project == "acme-orders-dev" && google_project_service.this.disable_on_destroy == false
    error_message = "the storage API must be enabled, and left on at destroy"
  }

  assert {
    condition     = output.bucket == "acme-orders-dev-docs-6c353f" && output.url == "gs://acme-orders-dev-docs-6c353f"
    error_message = "the outputs must be the bucket's name and URL"
  }
}

# Google gives what is in a new bucket to everyone with roles/viewer on the project.
run "viewers_get_nothing" {
  command = plan

  assert {
    condition = toset([for grant in google_storage_bucket_iam_binding.no_legacy_readers : "${grant.bucket} ${grant.role} ${length(grant.members)} ${length(grant.condition)}"]) == toset([
      "acme-orders-dev-docs-6c353f roles/storage.legacyBucketReader 0 0",
      "acme-orders-dev-docs-6c353f roles/storage.legacyObjectReader 0 0",
    ])
    error_message = "both legacy reader roles of this bucket must be left with nobody"
  }
}

# The two rules every bucket has.
run "tidies_up" {
  command = plan

  assert {
    condition     = length(google_storage_bucket.this.lifecycle_rule) == 2
    error_message = "there must be no rule beyond those asked for"
  }

  assert {
    condition = (
      length([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]) == 1
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).age == 7
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).days_since_noncurrent_time == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).with_state == "ANY"
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).num_newer_versions == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).created_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).custom_time_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).days_since_custom_time == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).noncurrent_time_before == null
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).matches_prefix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).matches_suffix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).matches_storage_class, [])) == 0
    )
    error_message = "unfinished uploads must be stopped after 7 days"
  }

  assert {
    condition = (
      length([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]) == 1
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).age == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).days_since_noncurrent_time == 30
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).with_state == "ARCHIVED"
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).num_newer_versions == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).created_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).custom_time_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).days_since_custom_time == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).noncurrent_time_before == null
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).matches_prefix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).matches_suffix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).matches_storage_class, [])) == 0
    )
    error_message = "only old versions must be deleted, 30 days after they are replaced"
  }
}

run "archive" {
  command = plan

  variables {
    archive_after_days = 90
  }

  assert {
    condition     = length(google_storage_bucket.this.lifecycle_rule) == 3
    error_message = "there must be no rule beyond those asked for"
  }

  assert {
    condition = (
      length([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]) == 1
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).age == 7
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).days_since_noncurrent_time == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).with_state == "ANY"
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).num_newer_versions == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).created_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).custom_time_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).days_since_custom_time == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).noncurrent_time_before == null
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).matches_prefix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).matches_suffix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).matches_storage_class, [])) == 0
    )
    error_message = "unfinished uploads must be stopped after 7 days"
  }

  assert {
    condition = (
      length([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]) == 1
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).age == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).days_since_noncurrent_time == 30
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).with_state == "ARCHIVED"
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).num_newer_versions == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).created_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).custom_time_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).days_since_custom_time == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).noncurrent_time_before == null
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).matches_prefix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).matches_suffix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete"]).condition).matches_storage_class, [])) == 0
    )
    error_message = "only old versions must be deleted, 30 days after they are replaced"
  }

  assert {
    condition = (
      length([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]) == 1
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).age == 90
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).days_since_noncurrent_time == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).with_state == "LIVE"
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).num_newer_versions == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).created_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).custom_time_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).days_since_custom_time == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).noncurrent_time_before == null
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).matches_prefix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).matches_suffix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).matches_storage_class, [])) == 0
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).action).storage_class == "ARCHIVE"
    )
    error_message = "current objects must move to ARCHIVE after the given days"
  }
}

run "expire" {
  command = plan

  variables {
    archive_after_days = 90
    expire_after_days  = 365
  }

  assert {
    condition     = length(google_storage_bucket.this.lifecycle_rule) == 4
    error_message = "there must be no rule beyond those asked for"
  }

  assert {
    condition = (
      length([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]) == 1
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).age == 7
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).days_since_noncurrent_time == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).with_state == "ANY"
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).num_newer_versions == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).created_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).custom_time_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).days_since_custom_time == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).noncurrent_time_before == null
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).matches_prefix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).matches_suffix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "AbortIncompleteMultipartUpload"]).condition).matches_storage_class, [])) == 0
    )
    error_message = "unfinished uploads must be stopped after 7 days"
  }

  assert {
    condition = (
      length([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "ARCHIVED"]) == 1
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "ARCHIVED"]).condition).age == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "ARCHIVED"]).condition).days_since_noncurrent_time == 30
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "ARCHIVED"]).condition).with_state == "ARCHIVED"
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "ARCHIVED"]).condition).num_newer_versions == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "ARCHIVED"]).condition).created_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "ARCHIVED"]).condition).custom_time_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "ARCHIVED"]).condition).days_since_custom_time == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "ARCHIVED"]).condition).noncurrent_time_before == null
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "ARCHIVED"]).condition).matches_prefix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "ARCHIVED"]).condition).matches_suffix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "ARCHIVED"]).condition).matches_storage_class, [])) == 0
    )
    error_message = "only old versions must be deleted, 30 days after they are replaced"
  }

  assert {
    condition = (
      length([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]) == 1
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).age == 90
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).days_since_noncurrent_time == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).with_state == "LIVE"
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).num_newer_versions == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).created_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).custom_time_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).days_since_custom_time == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).noncurrent_time_before == null
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).matches_prefix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).matches_suffix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).condition).matches_storage_class, [])) == 0
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "SetStorageClass"]).action).storage_class == "ARCHIVE"
    )
    error_message = "current objects must move to ARCHIVE after the given days"
  }

  assert {
    condition = (
      length([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "LIVE"]) == 1
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "LIVE"]).condition).age == 365
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "LIVE"]).condition).days_since_noncurrent_time == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "LIVE"]).condition).with_state == "LIVE"
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "LIVE"]).condition).num_newer_versions == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "LIVE"]).condition).created_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "LIVE"]).condition).custom_time_before == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "LIVE"]).condition).days_since_custom_time == null
      && one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "LIVE"]).condition).noncurrent_time_before == null
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "LIVE"]).condition).matches_prefix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "LIVE"]).condition).matches_suffix, [])) == 0
      && length(coalesce(one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "LIVE"]).condition).matches_storage_class, [])) == 0
    )
    error_message = "current objects must be deleted after expire_after_days"
  }
}

run "expire_without_archive" {
  command = plan

  variables {
    expire_after_days = 1
  }

  assert {
    condition     = length(google_storage_bucket.this.lifecycle_rule) == 3
    error_message = "there must be no rule beyond those asked for"
  }

  assert {
    condition     = one(one([for rule in google_storage_bucket.this.lifecycle_rule : rule if one(rule.action).type == "Delete" && one(rule.condition).with_state == "LIVE"]).condition).age == 1
    error_message = "current objects must be deleted after expire_after_days"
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

run "no_expiry_days" {
  command = plan

  variables {
    expire_after_days = 0
  }

  expect_failures = [var.expire_after_days]
}

run "part_of_an_expiry_day" {
  command = plan

  variables {
    expire_after_days = 1.5
  }

  expect_failures = [var.expire_after_days]
}

# The same pattern and name in two projects: bucket names are shared by everyone.
run "one_project" {
  command = plan

  variables {
    context = {
      boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east1" }
      naming   = { pattern = "acme-{resource}" }
      tags     = {}
    }
  }

  assert {
    condition     = output.bucket == "acme-docs-6c353f"
    error_message = "the name must end in the hash of the project ID"
  }
}

run "another_project" {
  command = plan

  variables {
    context = {
      boundary = { cloud = "gcp", id = "acme-billing-dev", cloud_id = "acme-billing-dev", app = "billing", env = "dev", region = "us-east1" }
      naming   = { pattern = "acme-{resource}" }
      tags     = {}
    }
  }

  assert {
    condition     = output.bucket == "acme-docs-fe72ab" && output.bucket != run.one_project.bucket
    error_message = "two projects must not plan the same bucket"
  }
}

# A bucket name is at most 63 characters.
run "long_name" {
  command = plan

  variables {
    name = "landing-files-of-the-orders-team-kept-for-a-very-long-time"
    context = {
      boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east1" }
      naming   = { pattern = "acme-{resource}" }
      tags     = {}
    }
  }

  assert {
    condition     = output.bucket == "acme-landing-files-of-the-orders-team-kept-for-a-very-lo-6cee44"
    error_message = "a long bucket name must be cut to 63 characters and end in the hash"
  }
}

# The cut drops the project's hash, so the final hash has to cover it.
run "long_name_in_another_project" {
  command = plan

  variables {
    name = "landing-files-of-the-orders-team-kept-for-a-very-long-time"
    context = {
      boundary = { cloud = "gcp", id = "acme-billing-dev", cloud_id = "acme-billing-dev", app = "billing", env = "dev", region = "us-east1" }
      naming   = { pattern = "acme-{resource}" }
      tags     = {}
    }
  }

  assert {
    condition     = output.bucket == "acme-landing-files-of-the-orders-team-kept-for-a-very-lo-8d24b0"
    error_message = "long names of two projects must differ"
  }
}

run "not_a_bucket_name" {
  command = plan

  variables {
    name = "Docs_files"
  }

  expect_failures = [google_storage_bucket.this]
}

run "no_days" {
  command = plan

  variables {
    archive_after_days = 0
  }

  expect_failures = [var.archive_after_days]
}
