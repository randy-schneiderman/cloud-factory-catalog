# The boundary's project. Its labels come from the provider's default_labels, which the factory sets.
resource "google_project" "this" {
  project_id          = var.boundary.id
  name                = var.boundary.id
  folder_id           = var.boundary.place_id
  billing_account     = var.org.billing_id
  auto_create_network = false
  deletion_policy     = "PREVENT"
}

# The contract's list, and nothing else. Whoever needs another API enables it. The guardrails come
# first: only with an API can anything be made in the project.
resource "google_project_service" "this" {
  for_each = toset([
    "serviceusage.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "compute.googleapis.com",
    "container.googleapis.com",
    "run.googleapis.com",
  ])

  project            = google_project.this.project_id
  service            = each.key
  disable_on_destroy = false

  depends_on = [google_org_policy_policy.guardrail]
}
