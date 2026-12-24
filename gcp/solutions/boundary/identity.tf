# What the team's pipeline runs as, and the one GitHub token subject that may do so.

locals {
  deploy_member = "serviceAccount:${google_service_account.deploy.email}"

  # The validation of deploy_subject makes sure that both are there.
  subject       = regex("^repo:[^/]+/[^@]+@(?P<repository_id>[0-9]+):environment:(?P<env>[^:]+):", var.deploy_subject)
  token_subject = "${local.subject.repository_id}:${local.subject.env}"
}

# Made directly: the module workload-identity refuses names that start with factory, and roles/iam.*.
# create_ignore_already_exists stays unset: it would take over an account that someone else made.
resource "google_service_account" "deploy" {
  project      = local.project
  account_id   = "factory-deploy"
  display_name = "Factory deploy identity"
  description  = "The team's pipeline runs as this. Managed by the cloud factory."

  depends_on = [google_project_service.this]
}

resource "google_iam_workload_identity_pool" "github" {
  project                   = local.project
  workload_identity_pool_id = "github"
  display_name              = "GitHub"

  depends_on = [google_project_service.this]
}

# With no audience named, Google accepts only tokens made for this provider's own full name.
resource "google_iam_workload_identity_pool_provider" "github" {
  project                            = local.project
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github"
  display_name                       = "GitHub Actions"

  # Google allows a subject of 127 bytes, which deploy_subject exceeds. The condition checks it.
  attribute_mapping = {
    "google.subject" = "assertion.repository_id + \":\" + assertion.environment"
  }
  attribute_condition = "assertion.sub == \"${var.deploy_subject}\""

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

# Last of all: nobody can act as the deploy identity before its limits are in place.
resource "google_service_account_iam_member" "trust" {
  service_account_id = google_service_account.deploy.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principal://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/subject/${local.token_subject}"

  depends_on = [
    google_iam_deny_policy.deploy,
    google_project_iam_custom_role.endpoint_user,
    google_project_iam_custom_role.model_user,
    google_iam_workload_identity_pool_provider.github,
  ]
}
