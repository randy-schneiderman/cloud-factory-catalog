output "url" {
  description = "Address of the API, which answers on the company network only."
  value       = module.service.url
}

output "database_host" {
  description = "Name of the database server, which leads to its private address."
  value       = module.postgres.host
}

output "database_name" {
  description = "Name of the database."
  value       = module.postgres.database
}

output "service_identity" {
  description = "Object (principal) ID of the managed identity the app runs as, for granting it roles."
  value       = module.identity.principal_id
}
