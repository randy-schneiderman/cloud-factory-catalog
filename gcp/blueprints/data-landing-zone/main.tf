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

resource "google_project_service" "this" {
  for_each = toset(["bigquery.googleapis.com", "cloudresourcemanager.googleapis.com"])

  project            = local.project
  service            = each.value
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

# The item makes no identity of its own: the team names who does what, and each name gets its grants.

# Adds files. It cannot read, replace or delete them.
resource "google_storage_bucket_iam_member" "ingest_landing" {
  for_each = toset(var.ingest_identities)

  bucket = module.landing.bucket
  role   = "roles/storage.objectCreator"
  member = each.value
}

resource "google_storage_bucket_iam_member" "transform_landing" {
  for_each = toset(var.transform_identities)

  bucket = module.landing.bucket
  role   = "roles/storage.objectViewer"
  member = each.value
}

resource "google_storage_bucket_iam_member" "transform_curated" {
  for_each = toset(var.transform_identities)

  bucket = module.curated.bucket
  role   = "roles/storage.objectUser"
  member = each.value
}

# A load job also reads the bucket's own settings, storage.buckets.get, which the roles above do not
# hold. This role holds that and no right to the files. Not a "legacy" role: object-store empties those.
resource "google_storage_bucket_iam_member" "transform_landing_bucket" {
  for_each = toset(var.transform_identities)

  bucket = module.landing.bucket
  role   = "roles/storage.bucketViewer"
  member = each.value
}

resource "google_storage_bucket_iam_member" "transform_curated_bucket" {
  for_each = toset(var.transform_identities)

  bucket = module.curated.bucket
  role   = "roles/storage.bucketViewer"
  member = each.value
}

resource "google_storage_bucket_iam_member" "reader_curated" {
  for_each = toset(var.reader_identities)

  bucket = module.curated.bucket
  role   = "roles/storage.objectViewer"
  member = each.value
}

# Running a query or a load is a right on the project. It gives no data: the dataset's list does.
resource "google_project_iam_member" "jobs" {
  for_each = toset(concat(var.transform_identities, var.reader_identities))

  project = local.project
  role    = "roles/bigquery.jobUser"
  member  = each.value

  depends_on = [google_project_service.this]
}

resource "google_bigquery_dataset" "curated" {
  project    = local.project
  location   = local.region
  dataset_id = replace(module.dataset_name.value, "-", "_")

  # A dataset with tables is not deleted, and this one not at all: see the README.
  delete_contents_on_destroy = false
  deletion_policy            = "PREVENT"

  # For 7 days, deleted tables and changed rows can be brought back.
  max_time_travel_hours = "168"

  # The whole list: an entry added by hand is removed by the next run. Without a list, Google lets
  # everyone who can read or write the project read or write the data. OWNER, WRITER and READER are
  # how the API names dataOwner, dataEditor and dataViewer. There must be an owner.
  access {
    role          = "OWNER"
    special_group = "projectOwners"
  }

  dynamic "access" {
    for_each = toset(var.transform_identities)

    content {
      role          = "WRITER"
      user_by_email = trimprefix(access.value, "serviceAccount:")
    }
  }

  # Who is also a writer reads with that.
  dynamic "access" {
    for_each = setsubtract(var.reader_identities, var.transform_identities)

    content {
      role           = "READER"
      user_by_email  = startswith(access.value, "group:") ? null : split(":", access.value)[1]
      group_by_email = startswith(access.value, "group:") ? split(":", access.value)[1] : null
    }
  }

  lifecycle {
    # A new name would mean a new, empty dataset and new buckets.
    prevent_destroy = true
  }

  # Everything, so that a removal stops at the dataset before anything else is destroyed.
  depends_on = [
    google_project_service.this,
    google_project_iam_member.jobs,
    google_storage_bucket_iam_member.ingest_landing,
    google_storage_bucket_iam_member.transform_landing,
    google_storage_bucket_iam_member.transform_landing_bucket,
    google_storage_bucket_iam_member.transform_curated,
    google_storage_bucket_iam_member.transform_curated_bucket,
    google_storage_bucket_iam_member.reader_curated,
    module.landing,
    module.curated,
  ]
}
