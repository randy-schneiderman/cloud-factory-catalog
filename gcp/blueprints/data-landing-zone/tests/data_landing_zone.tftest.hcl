# The dataset, who may reach what, and the names, as planned. What the two bucket modules are given
# (archive_after_days among it) cannot be seen from here: see wiring.yaml.

mock_provider "google" {
  source = "../../mocks"
}

# All service accounts share one email in the mocks, and there are three here.
override_resource {
  override_during = plan
  target          = module.ingest.google_service_account.this
  values          = { email = "ingest@acme-orders-dev.iam.gserviceaccount.com" }
}

override_resource {
  override_during = plan
  target          = module.transform.google_service_account.this
  values          = { email = "transform@acme-orders-dev.iam.gserviceaccount.com" }
}

override_resource {
  override_during = plan
  target          = module.reader.google_service_account.this
  values          = { email = "reader@acme-orders-dev.iam.gserviceaccount.com" }
}

variables {
  context = {
    boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east1" }
    naming   = { pattern = "acme-orders-dev-{resource}" }
    tags     = { app = "orders" }
  }
}

run "warehouse" {
  command = plan

  assert {
    condition     = google_bigquery_dataset.curated.location == "us-east1" && google_bigquery_dataset.curated.project == "acme-orders-dev"
    error_message = "the dataset is in the boundary's project and region, never a multi-region"
  }

  assert {
    condition     = google_bigquery_dataset.curated.dataset_id == "acme_orders_dev_data_curated"
    error_message = "the dataset follows the naming pattern, with _ where a dataset allows no hyphen"
  }

  assert {
    condition     = google_bigquery_dataset.curated.delete_contents_on_destroy == false && google_bigquery_dataset.curated.deletion_policy == "PREVENT"
    error_message = "a run may delete neither the tables nor the dataset"
  }

  assert {
    condition     = google_bigquery_dataset.curated.default_table_expiration_ms == null && google_bigquery_dataset.curated.default_partition_expiration_ms == null
    error_message = "tables and partitions must not expire on their own"
  }

  assert {
    condition     = google_project_service.bigquery.service == "bigquery.googleapis.com" && google_project_service.bigquery.disable_on_destroy == false
    error_message = "the BigQuery API is enabled, and left on"
  }
}

# The list is the whole of who may use the dataset: without it Google adds everyone who can read or
# write the project.
run "dataset_access" {
  command = plan

  assert {
    condition = toset([for a in google_bigquery_dataset.curated.access :
      "${a.role} ${a.special_group == null ? "" : a.special_group} ${a.user_by_email == null ? "" : a.user_by_email}"]) == toset([
      "OWNER projectOwners ",
      "WRITER  transform@acme-orders-dev.iam.gserviceaccount.com",
      "READER  reader@acme-orders-dev.iam.gserviceaccount.com",
    ])
    error_message = "exactly the project's owners, the transform identity and the reader, nobody else"
  }

  assert {
    condition = length(google_bigquery_dataset.curated.access) == 3 && alltrue([for a in google_bigquery_dataset.curated.access :
      a.domain == null && a.group_by_email == null && a.iam_member == null && length(a.view) == 0 && length(a.dataset) == 0 && length(a.routine) == 0
    ])
    error_message = "no entry of any other kind, allUsers as an IAM member included"
  }
}

run "bucket_grants" {
  command = plan

  assert {
    condition     = google_storage_bucket_iam_member.ingest_landing.bucket == module.landing.bucket && google_storage_bucket_iam_member.ingest_landing.role == "roles/storage.objectCreator" && google_storage_bucket_iam_member.ingest_landing.member == "serviceAccount:ingest@acme-orders-dev.iam.gserviceaccount.com"
    error_message = "ingest may add files to landing, and neither read, replace nor delete them"
  }

  assert {
    condition     = google_storage_bucket_iam_member.transform_landing.bucket == module.landing.bucket && google_storage_bucket_iam_member.transform_landing.role == "roles/storage.objectViewer" && google_storage_bucket_iam_member.transform_landing.member == "serviceAccount:transform@acme-orders-dev.iam.gserviceaccount.com"
    error_message = "transform only reads landing"
  }

  assert {
    condition     = google_storage_bucket_iam_member.transform_curated.bucket == module.curated.bucket && google_storage_bucket_iam_member.transform_curated.role == "roles/storage.objectUser" && google_storage_bucket_iam_member.transform_curated.member == "serviceAccount:transform@acme-orders-dev.iam.gserviceaccount.com"
    error_message = "transform writes the objects of curated, without rights over the bucket"
  }
}

run "job_role_only_on_the_project" {
  command = plan

  assert {
    condition = { for k, g in google_project_iam_member.jobs : k => "${g.role} ${g.member} ${g.project}" } == {
      transform = "roles/bigquery.jobUser serviceAccount:transform@acme-orders-dev.iam.gserviceaccount.com acme-orders-dev"
      reader    = "roles/bigquery.jobUser serviceAccount:reader@acme-orders-dev.iam.gserviceaccount.com acme-orders-dev"
    }
    error_message = "on the project, only the right to run queries, and none for ingest"
  }
}

run "outputs" {
  command = plan

  assert {
    condition     = output.landing_storage == module.landing.bucket && startswith(output.landing_storage, "acme-orders-dev-data-landing-") && output.curated_storage == module.curated.bucket && startswith(output.curated_storage, "acme-orders-dev-data-curated-")
    error_message = "the two bucket names"
  }
}

run "another_name" {
  command = plan

  variables {
    name = "sales-eu"
  }

  assert {
    condition     = google_bigquery_dataset.curated.dataset_id == "acme_orders_dev_sales_eu_curated" && startswith(output.landing_storage, "acme-orders-dev-sales-eu-landing-")
    error_message = "name keeps two uses apart"
  }
}

# Other values than the defaults, for wiring.yaml.
run "wired" {
  command = plan

  variables {
    name               = "sales"
    archive_after_days = 200
  }
}

run "another_region" {
  command = plan

  variables {
    context = {
      boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev", app = "orders", env = "dev", region = "europe-west1" }
      naming   = { pattern = "acme-orders-dev-{resource}" }
      tags     = {}
    }
  }

  assert {
    condition     = google_bigquery_dataset.curated.location == "europe-west1"
    error_message = "the region is the boundary's"
  }
}

run "archive_too_soon" {
  command = plan

  variables {
    archive_after_days = 29
  }

  expect_failures = [var.archive_after_days]
}

run "archive_not_whole" {
  command = plan

  variables {
    archive_after_days = 30.5
  }

  expect_failures = [var.archive_after_days]
}

run "archive_too_late" {
  command = plan

  variables {
    archive_after_days = 3651
  }

  expect_failures = [var.archive_after_days]
}

run "bad_name" {
  command = plan

  variables {
    name = "Data_1"
  }

  expect_failures = [var.name]
}
