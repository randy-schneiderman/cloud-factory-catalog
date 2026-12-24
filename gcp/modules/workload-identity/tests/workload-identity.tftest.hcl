mock_provider "google" {
  source = "../../mocks"
}

variables {
  context = {
    boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east1" }
    naming   = { pattern = "acme-orders-dev-{resource}" }
    tags     = { app = "orders" }
  }
  name = "api"
}

run "account" {
  variables {
    project_roles = ["roles/cloudsql.client", "roles/logging.logWriter"]
  }

  assert {
    condition     = google_service_account.this.account_id == "acme-orders-dev-api" && google_service_account.this.project == "acme-orders-dev" && google_service_account.this.create_ignore_already_exists == null
    error_message = "the service account must be named by the pattern, in the boundary's project"
  }

  assert {
    condition     = length(google_project_iam_member.this) == 2 && toset([for grant in google_project_iam_member.this : grant.role]) == toset(["roles/cloudsql.client", "roles/logging.logWriter"])
    error_message = "there must be one grant for each role"
  }

  assert {
    condition     = alltrue([for grant in google_project_iam_member.this : grant.project == "acme-orders-dev" && grant.member == "serviceAccount:${google_service_account.this.email}"])
    error_message = "every grant must be to this service account, in the boundary's project"
  }

  assert {
    condition     = output.email == google_service_account.this.email && output.member == "serviceAccount:${google_service_account.this.email}"
    error_message = "the outputs must be the account's email and IAM member"
  }

  assert {
    condition     = toset([for api in google_project_service.this : api.service]) == toset(["iam.googleapis.com", "cloudresourcemanager.googleapis.com"]) && alltrue([for api in google_project_service.this : api.disable_on_destroy == false && api.project == "acme-orders-dev"])
    error_message = "the APIs used must be enabled, and left on at destroy"
  }
}

run "no_roles" {
  assert {
    condition     = length(google_project_iam_member.this) == 0
    error_message = "without roles nothing is granted"
  }
}

run "long_name" {
  command = plan

  variables {
    name = "orders-archive-one"
  }

  assert {
    condition     = google_service_account.this.account_id == "acme-orders-dev-orders-f0d8b1"
    error_message = "the ID must be cut to 30 characters"
  }
}

# A company's pattern may be just {resource}. A service account ID needs 6 characters.
run "short_name" {
  command = plan

  variables {
    context = {
      boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east1" }
      naming   = { pattern = "{resource}" }
      tags     = {}
    }
  }

  assert {
    condition     = google_service_account.this.account_id == "api-14c252"
    error_message = "a short ID must be lengthened to a valid one"
  }
}

run "refuses_owner" {
  command = plan

  variables {
    project_roles = ["roles/cloudsql.client", "roles/owner"]
  }

  expect_failures = [var.project_roles]
}

run "refuses_editor" {
  command = plan

  variables {
    project_roles = ["roles/cloudsql.client", "roles/editor"]
  }

  expect_failures = [var.project_roles]
}

run "refuses_iam" {
  command = plan

  variables {
    project_roles = ["roles/cloudsql.client", "roles/iam.serviceAccountUser"]
  }

  expect_failures = [var.project_roles]
}

# It could grant itself any role on the project.
run "refuses_project_iam_admin" {
  command = plan

  variables {
    project_roles = ["roles/cloudsql.client", "roles/resourcemanager.projectIamAdmin"]
  }

  expect_failures = [var.project_roles]
}

# factory-* names are the factory's own, such as the deploy identity.
run "refuses_factory" {
  command = plan

  variables {
    name = "factory-deploy"
    context = {
      boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east1" }
      naming   = { pattern = "{resource}" }
      tags     = {}
    }
  }

  expect_failures = [google_service_account.this]
}
