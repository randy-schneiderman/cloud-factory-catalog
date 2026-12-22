output "email" {
  description = "Email of the service account."
  value       = google_service_account.this.email
}

output "member" {
  description = "The service account as an IAM member, serviceAccount:<email>."
  value       = "serviceAccount:${google_service_account.this.email}"
}
