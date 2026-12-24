output "url" {
  description = "Address of the API, which answers signed-in callers on the company network."
  value       = module.service.url
}

output "database_host" {
  description = "Address of the database in the company's subnet."
  value       = module.postgres.host
}

output "database_name" {
  description = "Name of the database."
  value       = module.postgres.database
}

output "service_identity" {
  description = "Email of the service account the app runs as."
  value       = module.identity.email
}
