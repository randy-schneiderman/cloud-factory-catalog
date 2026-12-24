output "landing_storage" {
  description = "Address of the landing container, where files are loaded."
  value       = "https://${module.store.name}.dfs.core.windows.net/${azurerm_storage_container.data["landing"].name}"
}

output "curated_storage" {
  description = "Address of the curated container."
  value       = "https://${module.store.name}.dfs.core.windows.net/${azurerm_storage_container.data["curated"].name}"
}

output "warehouse" {
  description = "Host name of the serverless SQL endpoint."
  value       = azurerm_synapse_workspace.this.connectivity_endpoints["sqlOnDemand"]
}
