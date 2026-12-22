module "account_id" {
  source     = "../names"
  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 30
}

locals {
  project = var.context.boundary.cloud_id
  # A service account ID has at least 6 characters, which a pattern of little more than
  # {resource} may not give.
  account_id = (length(module.account_id.value) >= 6 ? module.account_id.value :
  "${module.account_id.value}-${substr(sha256(module.account_id.value), 0, 6)}")
}

resource "google_project_service" "this" {
  for_each = toset(["cloudresourcemanager.googleapis.com", "iam.googleapis.com"])

  project            = local.project
  service            = each.value
  disable_on_destroy = false
}

resource "google_service_account" "this" {
  project    = local.project
  account_id = local.account_id

  depends_on = [google_project_service.this]
}

resource "google_project_iam_member" "this" {
  for_each = toset(var.project_roles)

  project = local.project
  role    = each.value
  member  = "serviceAccount:${google_service_account.this.email}"
}
