output "cluster_name" {
  description = "Name of the cluster."
  value       = azurerm_kubernetes_cluster.this.name
}

output "cluster_endpoint" {
  description = "Address of the cluster's API server, which leads to a private address."
  value       = "https://${azurerm_kubernetes_cluster.this.fqdn}"
}

output "workload_identity" {
  description = "Client ID of the workload's managed identity, for the annotation of its service account."
  value       = module.workload.client_id
}

output "backend_storage" {
  description = "Name of the storage account the workload may read and write. Its container is `data`."
  value       = module.backend.name
}
