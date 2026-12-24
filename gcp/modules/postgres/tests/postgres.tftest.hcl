mock_provider "google" {
  source = "../../mocks"
}

variables {
  context = {
    boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east1" }
    naming   = { pattern = "acme-orders-dev-{resource}" }
    tags     = { app = "orders", owner = "team-orders" }
    network = {
      id      = "projects/acme-network/global/networks/shared-dev"
      subnets = ["projects/acme-network/regions/us-east1/subnetworks/apps"]
    }
  }
  name              = "api"
  size              = "small"
  backup_days       = 10
  high_availability = false
  client            = { email = "acme-orders-dev-api@acme-orders-dev.iam.gserviceaccount.com" }
  subnet_id         = "projects/acme-network/regions/us-east1/subnetworks/apps"
}

run "private" {
  assert {
    condition     = one(one(google_sql_database_instance.this.settings).ip_configuration).ipv4_enabled == false && length(one(one(google_sql_database_instance.this.settings).ip_configuration).authorized_networks) == 0
    error_message = "the database must have no public address"
  }

  assert {
    condition     = one(one(google_sql_database_instance.this.settings).ip_configuration).ssl_mode == "ENCRYPTED_ONLY"
    error_message = "a connection without TLS must be refused"
  }

  assert {
    condition     = one(one(one(google_sql_database_instance.this.settings).ip_configuration).psc_config).psc_enabled == true && one(one(one(google_sql_database_instance.this.settings).ip_configuration).psc_config).allowed_consumer_projects == toset(["acme-orders-dev"])
    error_message = "only this project may make an endpoint to the database"
  }
}

run "endpoint" {
  assert {
    condition     = google_compute_address.this.address_type == "INTERNAL" && google_compute_address.this.subnetwork == "projects/acme-network/regions/us-east1/subnetworks/apps" && google_compute_address.this.region == "us-east1" && google_compute_address.this.project == "acme-orders-dev"
    error_message = "the address must be an internal one in the company's subnet, held by the boundary's project"
  }

  assert {
    condition     = google_compute_forwarding_rule.this.target == google_sql_database_instance.this.psc_service_attachment_link && google_compute_forwarding_rule.this.ip_address == google_compute_address.this.id && google_compute_forwarding_rule.this.network == "projects/acme-network/global/networks/shared-dev" && google_compute_forwarding_rule.this.project == "acme-orders-dev" && google_compute_forwarding_rule.this.region == "us-east1"
    error_message = "the endpoint must lead from that address, in the company's network, to this database"
  }

  assert {
    condition     = google_compute_forwarding_rule.this.load_balancing_scheme == ""
    error_message = "an endpoint has no load balancing scheme; the provider's default is EXTERNAL"
  }

  assert {
    condition     = google_compute_forwarding_rule.this.no_automate_dns_zone == true
    error_message = "the endpoint must not make a DNS zone in the company's network"
  }

  assert {
    condition     = output.host == "10.20.0.5"
    error_message = "host must be the endpoint's address"
  }
}

# The app has no connection name and no roles/cloudsql.client, so a connector could not work.
run "direct" {
  assert {
    condition     = one(google_sql_database_instance.this.settings).connector_enforcement == "NOT_REQUIRED"
    error_message = "a direct connection must be accepted"
  }
}

run "sign_in" {
  assert {
    condition     = google_sql_user.this.type == "CLOUD_IAM_SERVICE_ACCOUNT" && google_sql_user.this.name == "acme-orders-dev-api@acme-orders-dev.iam" && output.user == "acme-orders-dev-api@acme-orders-dev.iam"
    error_message = "the user must be the service account, without .gserviceaccount.com"
  }

  assert {
    condition     = { for flag in one(google_sql_database_instance.this.settings).database_flags : flag.name => flag.value }["cloudsql.iam_authentication"] == "on"
    error_message = "IAM sign-in must be on"
  }

  assert {
    condition     = google_sql_user.this.password == null && google_sql_user.this.password_wo_version == null && google_sql_database_instance.this.root_password == null && google_sql_database_instance.this.root_password_wo_version == null
    error_message = "there must be no password"
  }

  assert {
    condition     = google_project_iam_member.sign_in.role == "roles/cloudsql.instanceUser" && google_project_iam_member.sign_in.member == "serviceAccount:acme-orders-dev-api@acme-orders-dev.iam.gserviceaccount.com" && google_project_iam_member.sign_in.project == "acme-orders-dev"
    error_message = "the service account must be allowed to sign in, and nothing more"
  }

  # Without a role in the database it could sign in and then do nothing.
  assert {
    condition     = google_sql_user.this.database_roles == tolist(["cloudsqlsuperuser"])
    error_message = "the app must be able to make its own tables"
  }
}

# Everyone who may read the project reads the database's log.
run "log_holds_no_data" {
  command = plan

  assert {
    condition = tomap({ for flag in one(google_sql_database_instance.this.settings).database_flags : flag.name => flag.value }) == tomap({
      "cloudsql.iam_authentication" = "on"
      "log_error_verbosity"         = "terse"
      "log_min_error_statement"     = "panic"
    })
    error_message = "the log may hold neither the text of a failed statement nor the DETAIL of an error, and no other flag may be set"
  }
}

run "instance" {
  assert {
    condition     = google_sql_database_instance.this.name == "acme-orders-dev-api" && google_sql_database_instance.this.project == "acme-orders-dev" && google_sql_database_instance.this.region == "us-east1" && one(google_sql_database_instance.this.settings).edition == "ENTERPRISE"
    error_message = "the instance must be named by the pattern, in the boundary's project and region"
  }

  assert {
    condition     = google_sql_database_instance.this.database_version == "POSTGRES_17"
    error_message = "a new major version is a change for every database already there"
  }

  assert {
    condition     = google_sql_database_instance.this.deletion_protection == true && one(google_sql_database_instance.this.settings).deletion_protection_enabled == true
    error_message = "both deletion protections must be on"
  }

  assert {
    condition     = one(google_sql_database_instance.this.settings).user_labels == tomap({ app = "orders", owner = "team-orders" })
    error_message = "the boundary's tags must be set here: the provider's default labels do not reach a Cloud SQL instance"
  }

  assert {
    condition     = google_sql_database.this.name == "app" && google_sql_database.this.instance == "acme-orders-dev-api" && google_sql_user.this.instance == "acme-orders-dev-api" && output.database == "app"
    error_message = "the database and the user must be on this instance"
  }

  assert {
    condition     = google_sql_database.this.deletion_policy == "PREVENT" && google_sql_user.this.deletion_policy == "PREVENT"
    error_message = "the database and its user go with the instance, never on their own: Terraform would drop them before the instance refuses"
  }

  assert {
    condition     = toset([for api in google_project_service.this : api.service]) == toset(["cloudresourcemanager.googleapis.com", "compute.googleapis.com", "servicedirectory.googleapis.com", "sqladmin.googleapis.com"]) && alltrue([for api in google_project_service.this : api.disable_on_destroy == false && api.project == "acme-orders-dev"])
    error_message = "the APIs used must be enabled, and left on at destroy"
  }
}

run "backups" {
  assert {
    condition     = one(one(google_sql_database_instance.this.settings).backup_configuration).enabled == true && one(one(google_sql_database_instance.this.settings).backup_configuration).point_in_time_recovery_enabled == true && one(one(google_sql_database_instance.this.settings).backup_configuration).transaction_log_retention_days == 7
    error_message = "daily backups and point-in-time recovery must be on"
  }

  # One a day, so the oldest of 11 is 10 days old.
  assert {
    condition     = one(one(one(google_sql_database_instance.this.settings).backup_configuration).backup_retention_settings).retained_backups == 11 && one(one(one(google_sql_database_instance.this.settings).backup_configuration).backup_retention_settings).retention_unit == "COUNT"
    error_message = "backups must reach backup_days back"
  }

  # Google's default is a multi-region, outside allowed_regions.
  assert {
    condition     = one(one(google_sql_database_instance.this.settings).backup_configuration).location == "us-east1"
    error_message = "backups must stay in the boundary's region"
  }

  assert {
    condition     = one(one(google_sql_database_instance.this.settings).final_backup_config).enabled == true && one(one(google_sql_database_instance.this.settings).final_backup_config).retention_days == 30
    error_message = "a last backup must outlive the instance by 30 days"
  }

  # Or the backup made by hand before a removal goes with the instance.
  assert {
    condition     = one(google_sql_database_instance.this.settings).retain_backups_on_delete == true
    error_message = "backups must outlive the instance"
  }
}

run "small" {
  command = plan

  assert {
    condition     = one(google_sql_database_instance.this.settings).tier == "db-custom-1-3840" && one(google_sql_database_instance.this.settings).availability_type == "ZONAL"
    error_message = "small is db-custom-1-3840, with no standby unless asked for"
  }
}

run "medium" {
  command = plan

  variables {
    size              = "medium"
    high_availability = true
  }

  assert {
    condition     = one(google_sql_database_instance.this.settings).tier == "db-custom-2-7680" && one(google_sql_database_instance.this.settings).availability_type == "REGIONAL"
    error_message = "medium is db-custom-2-7680, and high availability is REGIONAL"
  }
}

run "large" {
  command = plan

  variables {
    size       = "large"
    extensions = ["vector"]
  }

  assert {
    condition     = one(google_sql_database_instance.this.settings).tier == "db-custom-4-15360"
    error_message = "large is db-custom-4-15360"
  }
}

run "refuses_size" {
  command = plan

  variables {
    size = "huge"
  }

  expect_failures = [var.size]
}

run "refuses_short_backups" {
  command = plan

  variables {
    backup_days = 6
  }

  expect_failures = [var.backup_days]
}

run "refuses_part_of_a_day" {
  command = plan

  variables {
    backup_days = 7.5
  }

  expect_failures = [var.backup_days]
}

run "refuses_a_person" {
  command = plan

  variables {
    client = { email = "someone@acme.example" }
  }

  expect_failures = [var.client]
}

run "refuses_unknown_extension" {
  command = plan

  variables {
    extensions = ["vector", "plpython3u"]
  }

  expect_failures = [var.extensions]
}

run "refuses_subnet_name" {
  command = plan

  variables {
    subnet_id = "apps"
  }

  expect_failures = [var.subnet_id]
}
