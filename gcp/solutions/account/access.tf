# People read, and never write.

locals {
  roles = {
    reader         = "roles/viewer"
    auditor        = "roles/iam.securityReviewer"
    billing_reader = one(google_project_iam_custom_role.billing_reader[*].name)
  }
}

resource "google_project_iam_custom_role" "billing_reader" {
  count = contains(var.access[*].role, "billing_reader") ? 1 : 0

  project     = google_project.this.project_id
  role_id     = "factoryBillingReader"
  title       = "Factory billing reader"
  description = "Sees this project and what it costs."
  permissions = ["billing.resourceCosts.get", "resourcemanager.projects.get"]
}

resource "google_project_iam_member" "access" {
  for_each = { for grant in var.access : "${grant.role}/${grant.group_id}" => grant }

  project = google_project.this.project_id
  role    = local.roles[each.value.role]
  member  = "group:${each.value.group_id}"
}
