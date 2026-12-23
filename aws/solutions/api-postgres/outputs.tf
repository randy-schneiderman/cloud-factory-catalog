output "url" {
  description = "Address of the API, reachable from the network's subnets only. HTTPS only with a certificate."
  value       = module.service.url
}

output "database_host" {
  description = "Host name of the database, on port 5432."
  value       = module.postgres.host
}

output "database_name" {
  description = "Name of the database."
  value       = module.postgres.database
}

output "service_identity" {
  description = "ARN of the role the API runs as."
  value       = module.service.role_arn
}
