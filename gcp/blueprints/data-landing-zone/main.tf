module "dataset_name" {
  source     = "../../modules/names"
  pattern    = var.context.naming.pattern
  name       = "${var.name}-curated"
  max_length = 1024
}

locals {
  project = var.context.boundary.cloud_id
  region  = var.context.boundary.region
}

resource "google_project_service" "bigquery" {
  project            = local.project
  service            = "bigquery.googleapis.com"
  disable_on_destroy = false
}

# Files come in here, and move to the ARCHIVE class after a while.
module "landing" {
  source             = "../../modules/object-store"
  context            = var.context
  name               = "${var.name}-landing"
  archive_after_days = var.archive_after_days
}

module "curated" {
  source  = "../../modules/object-store"
  context = var.context
  name    = "${var.name}-curated"
}

# Three identities, one for each thing done with the data. They have no keys.
module "ingest" {
  source  = "../../modules/workload-identity"
  context = var.context
  name    = "${var.name}-ingest"
}

module "transform" {
  source  = "../../modules/workload-identity"
  context = var.context
  name    = "${var.name}-transform"
}

module "reader" {
  source  = "../../modules/workload-identity"
  context = var.context
  name    = "${var.name}-read"
}

# Adds files. It cannot read, replace or delete them.
resource "google_storage_bucket_iam_member" "ingest_landing" {
  bucket = module.landing.bucket
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${module.ingest.email}"
}

resource "google_storage_bucket_iam_member" "transform_landing" {
  bucket = module.landing.bucket
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${module.transform.email}"
}

resource "google_storage_bucket_iam_member" "transform_curated" {
  bucket = module.curated.bucket
  role   = "roles/storage.objectUser"
  member = "serviceAccount:${module.transform.email}"
}

# Running a query or a load is a right on the project. It gives no data: the dataset's list does.
# Here rather than by the module, so that the tests see which roles there are.
resource "google_project_iam_member" "jobs" {
  for_each = { transform = module.transform.email, reader = module.reader.email }

  project = local.project
  role    = "roles/bigquery.jobUser"
  member  = "serviceAccount:${each.value}"
}

resource "google_bigquery_dataset" "curated" {
  project    = local.project
  location   = local.region
  dataset_id = replace(module.dataset_name.value, "-", "_")

  # A dataset with tables is not deleted, and this one not at all: see the README.
  delete_contents_on_destroy = false
  deletion_policy            = "PREVENT"

  # The whole list: an entry added by hand is removed by the next run. Without a list, Google lets
  # everyone who can read or write the project read or write the data. OWNER, WRITER and READER are
  # how the API names dataOwner, dataEditor and dataViewer. There must be an owner.
  access {
    role          = "OWNER"
    special_group = "projectOwners"
  }

  access {
    role          = "WRITER"
    user_by_email = module.transform.email
  }

  access {
    role          = "READER"
    user_by_email = module.reader.email
  }

  lifecycle {
    # A new name would mean a new, empty dataset and new buckets.
    prevent_destroy = true
  }

  # Everything, so that a removal stops at the dataset before anything else is destroyed.
  depends_on = [
    google_project_service.bigquery,
    google_project_iam_member.jobs,
    google_storage_bucket_iam_member.ingest_landing,
    google_storage_bucket_iam_member.transform_landing,
    google_storage_bucket_iam_member.transform_curated,
    module.landing,
    module.curated,
  ]
}
