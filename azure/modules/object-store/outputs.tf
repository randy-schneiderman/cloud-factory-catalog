output "id" {
  description = "Resource ID of the storage account."
  value       = azurerm_storage_account.this.id
}

output "name" {
  description = "Name of the storage account."
  value       = azurerm_storage_account.this.name
}

output "blob_endpoint" {
  description = "Address of the blob service, such as `https://<name>.blob.core.windows.net/`."
  value       = azurerm_storage_account.this.primary_blob_endpoint
}
