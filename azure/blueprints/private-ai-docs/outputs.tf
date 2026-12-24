output "url" {
  description = "Address of the app, which answers on the company network only."
  value       = module.service.url
}

output "documents_storage" {
  description = "Address of the documents container, which is reached on the company network only."
  value       = local.documents_url
}

output "service_identity" {
  description = "Object (principal) ID of the managed identity the app runs as, for granting it roles."
  value       = module.identity.principal_id
}
