module "resource_name" {
  source     = "../names"
  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 63
}

locals {
  project = var.context.boundary.cloud_id
  region  = var.context.boundary.region
  tiers = {
    small  = "db-custom-1-3840"
    medium = "db-custom-2-7680"
    large  = "db-custom-4-15360"
  }
}

resource "google_project_service" "this" {
  for_each = toset([
    "cloudresourcemanager.googleapis.com",
    "compute.googleapis.com",
    "servicedirectory.googleapis.com", # Google lists each endpoint there
    "sqladmin.googleapis.com",
  ])

  project            = local.project
  service            = each.value
  disable_on_destroy = false
}

resource "google_sql_database_instance" "this" {
  project          = local.project
  name             = module.resource_name.value
  region           = local.region
  database_version = "POSTGRES_17"

  # This one stops Terraform; deletion_protection_enabled below stops everyone.
  deletion_protection = true

  settings {
    tier                        = local.tiers[var.size]
    edition                     = "ENTERPRISE"
    availability_type           = var.high_availability ? "REGIONAL" : "ZONAL"
    deletion_protection_enabled = true
    # Or the backup made by hand before a removal would go with the instance.
    retain_backups_on_delete = true
    # The provider's default_labels do not reach this resource.
    user_labels = var.context.tags
    # The app connects directly, not through a Cloud SQL connector.
    connector_enforcement = "NOT_REQUIRED"

    database_flags {
      name  = "cloudsql.iam_authentication"
      value = "on"
    }

    # Everyone who may read the project reads the log. So it holds neither the text of a failed
    # statement nor the DETAIL of an error, which can quote a row.
    database_flags {
      name  = "log_min_error_statement"
      value = "panic"
    }

    database_flags {
      name  = "log_error_verbosity"
      value = "terse"
    }

    ip_configuration {
      ipv4_enabled = false
      ssl_mode     = "ENCRYPTED_ONLY"

      psc_config {
        psc_enabled               = true
        allowed_consumer_projects = [local.project]
      }
    }

    backup_configuration {
      enabled = true
      # Google's default is a multi-region, which allowed_regions may refuse.
      location                       = local.region
      point_in_time_recovery_enabled = true
      transaction_log_retention_days = 7 # the most this edition allows

      # One a day: it takes one more for the oldest to be backup_days old.
      backup_retention_settings {
        retained_backups = var.backup_days + 1
        retention_unit   = "COUNT"
      }
    }

    final_backup_config {
      enabled        = true
      retention_days = 30
    }
  }

  depends_on = [google_project_service.this]
}

# PREVENT: Terraform removes these before it gets to the instance and its protection, so without it
# taking the item out would drop the data. Both go with the instance once that is deleted by hand.
resource "google_sql_database" "this" {
  project         = local.project
  instance        = google_sql_database_instance.this.name
  name            = "app"
  deletion_policy = "PREVENT"
}

resource "google_sql_user" "this" {
  project  = local.project
  instance = google_sql_database_instance.this.name
  # The form Cloud SQL wants for a service account.
  name = trimsuffix(var.client.email, ".gserviceaccount.com")
  type = "CLOUD_IAM_SERVICE_ACCOUNT"
  # A new IAM user may do nothing, and no one else could give it rights: there is no password user.
  database_roles  = ["cloudsqlsuperuser"]
  deletion_policy = "PREVENT"
}

resource "google_project_iam_member" "sign_in" {
  project = local.project
  role    = "roles/cloudsql.instanceUser"
  member  = "serviceAccount:${var.client.email}"

  depends_on = [google_project_service.this]
}

# The database's endpoint in the company's subnet. Both resources belong to this project.
resource "google_compute_address" "this" {
  project      = local.project
  region       = local.region
  name         = module.resource_name.value
  address_type = "INTERNAL"
  subnetwork   = var.subnet_id

  depends_on = [google_project_service.this]
}

resource "google_compute_forwarding_rule" "this" {
  project    = local.project
  region     = local.region
  name       = module.resource_name.value
  network    = var.context.network.id
  ip_address = google_compute_address.this.id
  target     = google_sql_database_instance.this.psc_service_attachment_link
  # Empty for Private Service Connect. The provider's default is EXTERNAL.
  load_balancing_scheme = ""
  # Such a zone would be in the company's network.
  no_automate_dns_zone = true

  # Google refuses to point an endpoint at another database.
  lifecycle {
    replace_triggered_by = [google_sql_database_instance.this.psc_service_attachment_link]
  }
}
