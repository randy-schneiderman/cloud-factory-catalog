# Realistic values for what the simulated google provider computes, shared by the tests of every
# gcp item. All IDs are invented. Anything not listed here is random text.
#
# Every resource of a type gets the same values: all service accounts share one email, and the
# google_project resource and data source share one number. A test with two of either must give
# them different values with override_resource or override_data.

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

mock_resource "google_compute_address" {
  defaults = {
    address = "10.20.0.5"
  }
}

mock_resource "google_sql_database_instance" {
  defaults = {
    psc_service_attachment_link = "projects/a1b2c3d4e5f6-tp/regions/us-east1/serviceAttachments/a-0123456789ab-psc-service-attachment-0123456789abcdef"
  }
}

mock_resource "google_cloud_run_v2_service" {
  defaults = {
    uri = "https://acme-orders-dev-api-123456789012.us-east1.run.app"
  }
}

mock_data "google_compute_subnetwork" {
  defaults = {
    secondary_ip_range = [
      { range_name = "pods", ip_cidr_range = "10.40.0.0/14" },
      { range_name = "services", ip_cidr_range = "10.44.0.0/20" },
    ]
  }
}

mock_resource "google_container_cluster" {
  defaults = {
    endpoint = "10.20.0.2"
  }
}
