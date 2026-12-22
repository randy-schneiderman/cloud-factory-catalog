output "email" {
  description = "Email of the service account, once it can be used."
  value       = google_service_account.this.email
  depends_on  = [time_sleep.account_is_visible]
}

output "details" {
  description = "A nested value with an empty field."
  value       = { name = google_service_account.this.account_id, note = null }
}

output "nothing" {
  description = "Always null."
  value       = null
}
