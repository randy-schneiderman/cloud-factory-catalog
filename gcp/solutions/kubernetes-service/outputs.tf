output "cluster_name" {
  description = "Name of the cluster."
  value       = google_container_cluster.this.name
}

output "cluster_endpoint" {
  description = "Address of the cluster's control plane, inside the company network."
  value       = "https://${google_container_cluster.this.endpoint}"
}

output "workload_identity" {
  description = "The workload as an IAM principal: one Kubernetes service account in one namespace."
  value       = local.workload
}

output "backend_storage" {
  description = "Name of the bucket the workload may read and write."
  value       = module.backend.bucket
}
