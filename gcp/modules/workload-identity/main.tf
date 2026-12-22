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

  # create_ignore_already_exists stays unset: it would adopt an account that someone else made.
  lifecycle {
    precondition {
      condition     = !startswith(local.account_id, "factory")
      error_message = "The service account ID ${local.account_id} starts with factory, which is kept for the factory's own accounts. Choose another name."
    }
  }

  depends_on = [google_project_service.this]
}

resource "google_project_iam_member" "this" {
  for_each = toset(var.project_roles)

  project = local.project
  role    = each.value
  member  = "serviceAccount:${google_service_account.this.email}"
}
