# Realistic values for what the simulated google provider computes, shared by the tests of every
# gcp item. All IDs are invented. Anything not listed here is random text.

mock_resource "google_project" {
  defaults = {
    number = "123456789012"
  }
}

mock_data "google_project" {
  defaults = {
    number = "123456789012"
  }
}

mock_resource "google_service_account" {
  defaults = {
    email     = "workload@acme-orders-dev.iam.gserviceaccount.com"
    member    = "serviceAccount:workload@acme-orders-dev.iam.gserviceaccount.com"
    name      = "projects/acme-orders-dev/serviceAccounts/workload@acme-orders-dev.iam.gserviceaccount.com"
    unique_id = "100000000000000000001"
  }
}

mock_resource "google_folder" {
  defaults = {
    folder_id = "345678901234"
    name      = "folders/345678901234"
  }
}

mock_resource "google_logging_project_sink" {
  defaults = {
    writer_identity = "serviceAccount:service-123456789012@gcp-sa-logging.iam.gserviceaccount.com"
  }
}

mock_resource "google_iam_workload_identity_pool" {
  defaults = {
    name = "projects/123456789012/locations/global/workloadIdentityPools/github"
  }
}

mock_resource "google_iam_workload_identity_pool_provider" {
  defaults = {
    name = "projects/123456789012/locations/global/workloadIdentityPools/github/providers/github"
  }
}
