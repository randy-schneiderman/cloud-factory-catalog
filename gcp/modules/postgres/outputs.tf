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
