output "host" {
  description = "Address of the database in the company's subnet. PostgreSQL's port, 5432."
  value       = google_compute_address.this.address

  # Whoever waits for the address gets a database it can sign in to.
  depends_on = [
    google_compute_forwarding_rule.this,
    google_project_iam_member.sign_in,
    google_sql_database.this,
    google_sql_user.this,
  ]
}

output "database" {
  description = "Name of the database."
  value       = google_sql_database.this.name
}

output "user" {
  description = "Database user of the service account."
  value       = google_sql_user.this.name
}

output "built" {
  description = "What the database was made with, so that the tests of a solution see that each setting arrives."
  value = {
    availability_type = google_sql_database_instance.this.settings[0].availability_type
    name              = google_sql_database_instance.this.name
    retained_backups  = google_sql_database_instance.this.settings[0].backup_configuration[0].backup_retention_settings[0].retained_backups
    subnet_id         = google_compute_address.this.subnetwork
    tier              = google_sql_database_instance.this.settings[0].tier
  }
}
