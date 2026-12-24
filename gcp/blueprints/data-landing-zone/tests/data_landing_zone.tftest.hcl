# The dataset, who may reach what, and the names, as planned. What the two bucket modules are given
# (archive_after_days among it) cannot be seen from here: see wiring.yaml.

mock_provider "google" {
  source = "../../mocks"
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
    condition     = google_bigquery_dataset.curated.max_time_travel_hours == "168"
    error_message = "tables and rows can be brought back for 7 days"
  }

  assert {
    condition     = toset([for api in google_project_service.this : "${api.service} ${api.project} ${api.disable_on_destroy}"]) == toset(["bigquery.googleapis.com acme-orders-dev false", "cloudresourcemanager.googleapis.com acme-orders-dev false"])
    error_message = "the APIs used here are enabled, and left on"
  }
}

# Unless someone is named, nobody gets anything. Without this list Google adds everyone who can read
# or write the project to the dataset.
run "nobody_named" {
  command = plan

  assert {
    condition = [for a in google_bigquery_dataset.curated.access :
    "${a.role} ${a.special_group}"] == ["OWNER projectOwners"]
    error_message = "the dataset's list holds the project's owners and nobody else"
  }

  assert {
    condition = (length(google_storage_bucket_iam_member.ingest_landing) + length(google_storage_bucket_iam_member.transform_landing) +
      length(google_storage_bucket_iam_member.transform_landing_bucket) + length(google_storage_bucket_iam_member.transform_curated) +
    length(google_storage_bucket_iam_member.transform_curated_bucket) + length(google_storage_bucket_iam_member.reader_curated) + length(google_project_iam_member.jobs)) == 0
    error_message = "no grant without a name"
  }
}

# One entry twice in a list, and one in all three.
run "identities" {
  command = plan

  variables {
    ingest_identities    = ["serviceAccount:load@acme-orders-dev.iam.gserviceaccount.com", "serviceAccount:all@acme-orders-dev.iam.gserviceaccount.com", "serviceAccount:load@acme-orders-dev.iam.gserviceaccount.com"]
    transform_identities = ["serviceAccount:dbt@acme-orders-dev.iam.gserviceaccount.com", "serviceAccount:all@acme-orders-dev.iam.gserviceaccount.com", "serviceAccount:dbt@acme-orders-dev.iam.gserviceaccount.com"]
    reader_identities    = ["group:analysts@acme.example", "user:kim@acme.example", "serviceAccount:report@acme-orders-dev.iam.gserviceaccount.com", "serviceAccount:all@acme-orders-dev.iam.gserviceaccount.com", "group:analysts@acme.example"]
  }

  assert {
    condition = toset([for g in google_storage_bucket_iam_member.ingest_landing : "${g.bucket == module.landing.bucket} ${g.role} ${g.member}"]) == toset([
      "true roles/storage.objectCreator serviceAccount:load@acme-orders-dev.iam.gserviceaccount.com",
      "true roles/storage.objectCreator serviceAccount:all@acme-orders-dev.iam.gserviceaccount.com",
    ])
    error_message = "ingest may add files to landing, and neither read, replace nor delete them"
  }

  assert {
    condition = toset([for g in google_storage_bucket_iam_member.transform_landing : "${g.bucket == module.landing.bucket} ${g.role} ${g.member}"]) == toset([
      "true roles/storage.objectViewer serviceAccount:dbt@acme-orders-dev.iam.gserviceaccount.com",
      "true roles/storage.objectViewer serviceAccount:all@acme-orders-dev.iam.gserviceaccount.com",
    ])
    error_message = "transform only reads the files of landing"
  }

  assert {
    condition = toset([for g in google_storage_bucket_iam_member.transform_curated : "${g.bucket == module.curated.bucket} ${g.role} ${g.member}"]) == toset([
      "true roles/storage.objectUser serviceAccount:dbt@acme-orders-dev.iam.gserviceaccount.com",
      "true roles/storage.objectUser serviceAccount:all@acme-orders-dev.iam.gserviceaccount.com",
    ])
    error_message = "transform writes the files of curated, without rights over the bucket"
  }

  # A load job also reads the bucket's own settings.
  assert {
    condition = toset(concat(
      [for g in google_storage_bucket_iam_member.transform_landing_bucket : "landing ${g.bucket == module.landing.bucket} ${g.role} ${g.member}"],
      [for g in google_storage_bucket_iam_member.transform_curated_bucket : "curated ${g.bucket == module.curated.bucket} ${g.role} ${g.member}"],
      )) == toset([
      "landing true roles/storage.bucketViewer serviceAccount:dbt@acme-orders-dev.iam.gserviceaccount.com",
      "landing true roles/storage.bucketViewer serviceAccount:all@acme-orders-dev.iam.gserviceaccount.com",
      "curated true roles/storage.bucketViewer serviceAccount:dbt@acme-orders-dev.iam.gserviceaccount.com",
      "curated true roles/storage.bucketViewer serviceAccount:all@acme-orders-dev.iam.gserviceaccount.com",
    ])
    error_message = "transform may see the two buckets themselves, for load jobs"
  }

  assert {
    condition = toset([for g in google_storage_bucket_iam_member.reader_curated : "${g.bucket == module.curated.bucket} ${g.role} ${g.member}"]) == toset([
      "true roles/storage.objectViewer group:analysts@acme.example",
      "true roles/storage.objectViewer user:kim@acme.example",
      "true roles/storage.objectViewer serviceAccount:report@acme-orders-dev.iam.gserviceaccount.com",
      "true roles/storage.objectViewer serviceAccount:all@acme-orders-dev.iam.gserviceaccount.com",
    ])
    error_message = "readers only read the files of curated, and nothing of landing"
  }

  assert {
    condition = toset([for g in google_project_iam_member.jobs : "${g.role} ${g.member} ${g.project}"]) == toset([for member in [
      "serviceAccount:dbt@acme-orders-dev.iam.gserviceaccount.com", "serviceAccount:all@acme-orders-dev.iam.gserviceaccount.com",
      "serviceAccount:report@acme-orders-dev.iam.gserviceaccount.com", "group:analysts@acme.example", "user:kim@acme.example",
    ] : "roles/bigquery.jobUser ${member} acme-orders-dev"]) && length(google_project_iam_member.jobs) == 5
    error_message = "on the project, only the right to run jobs, once each, and none for ingest"
  }

  # Who is in transform and reader has WRITER, which reads too.
  assert {
    condition = toset([for a in google_bigquery_dataset.curated.access :
      "${a.role} ${a.special_group == null ? "-" : a.special_group} ${a.user_by_email == null ? "-" : a.user_by_email} ${a.group_by_email == null ? "-" : a.group_by_email}"]) == toset([
      "OWNER projectOwners - -",
      "WRITER - dbt@acme-orders-dev.iam.gserviceaccount.com -",
      "WRITER - all@acme-orders-dev.iam.gserviceaccount.com -",
      "READER - report@acme-orders-dev.iam.gserviceaccount.com -",
      "READER - kim@acme.example -",
      "READER - - analysts@acme.example",
    ])
    error_message = "exactly the owners, transform and reader, and nothing for ingest"
  }

  assert {
    condition = length(google_bigquery_dataset.curated.access) == 6 && alltrue([for a in google_bigquery_dataset.curated.access :
      a.domain == null && a.iam_member == null && length(a.view) == 0 && length(a.dataset) == 0 && length(a.routine) == 0
    ])
    error_message = "no entry of any other kind, allUsers as an IAM member included"
  }
}

run "outputs" {
  command = plan

  assert {
    condition     = output.landing_storage == module.landing.bucket && startswith(output.landing_storage, "acme-orders-dev-data-landing-") && output.curated_storage == module.curated.bucket && startswith(output.curated_storage, "acme-orders-dev-data-curated-")
    error_message = "the two bucket names"
  }

  assert {
    condition     = output.warehouse == "projects/acme-orders-dev/datasets/acme_orders_dev_data_curated"
    error_message = "the warehouse is projects/<project>/datasets/<dataset>"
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

run "ingest_group" {
  command = plan

  variables {
    ingest_identities = ["group:analysts@acme.example"]
  }

  expect_failures = [var.ingest_identities]
}

run "transform_user" {
  command = plan

  variables {
    transform_identities = ["user:kim@acme.example"]
  }

  expect_failures = [var.transform_identities]
}

run "reader_everyone" {
  command = plan

  variables {
    reader_identities = ["allUsers"]
  }

  expect_failures = [var.reader_identities]
}

run "reader_domain" {
  command = plan

  variables {
    reader_identities = ["domain:acme.example"]
  }

  expect_failures = [var.reader_identities]
}

run "ingest_everyone" {
  command = plan

  variables {
    ingest_identities = ["allAuthenticatedUsers"]
  }

  expect_failures = [var.ingest_identities]
}

run "transform_bare_email" {
  command = plan

  variables {
    transform_identities = ["dbt@acme-orders-dev.iam.gserviceaccount.com"]
  }

  expect_failures = [var.transform_identities]
}
