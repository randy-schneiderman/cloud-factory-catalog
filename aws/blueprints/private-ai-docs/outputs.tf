output "url" {
  description = "Address of the app: https and your hostname with a certificate, else http and the load balancer's own name."
  value       = module.service.url
}

output "documents_storage" {
  description = "Name of the S3 bucket that holds the documents."
  value       = module.documents.bucket
}

output "service_identity" {
  description = "ARN of the role the app runs as."
  value       = module.service.role_arn
}
