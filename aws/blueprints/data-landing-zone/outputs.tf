# All wait for the lock, which comes last: nothing is used before it is in place.
output "landing_storage" {
  description = "Name of the landing bucket."
  value       = module.landing.bucket
  depends_on  = [aws_cloudwatch_log_group.lock]
}

output "curated_storage" {
  description = "Name of the curated bucket."
  value       = module.curated.bucket
  depends_on  = [aws_cloudwatch_log_group.lock]
}

output "warehouse" {
  description = "Name of the Athena workgroup that readers use. Transforms use <name>.transform."
  value       = local.warehouse
  depends_on  = [aws_cloudwatch_log_group.lock]
}
