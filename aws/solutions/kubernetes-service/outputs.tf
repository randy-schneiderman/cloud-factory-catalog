output "cluster_name" {
  description = "Name of the cluster."
  value       = aws_eks_cluster.this.name
}

output "cluster_endpoint" {
  description = "Address of the cluster's API, inside the company network."
  value       = aws_eks_cluster.this.endpoint
}

output "workload_identity" {
  description = "ARN of the role that the workload's pods get."
  value       = module.workload_role.role_arn
}

output "backend_storage" {
  description = "Name of the bucket the workload may read and write."
  value       = module.backend.bucket
}
