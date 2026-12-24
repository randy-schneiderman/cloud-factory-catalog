output "url" {
  description = "Address of the app, which answers signed-in callers on the company network."
  value       = module.service.url
}

output "documents_storage" {
  description = "Name of the bucket that holds the documents."
  value       = module.documents.bucket
}

output "service_identity" {
  description = "Email of the service account the app runs as."
  value       = module.identity.email
}
