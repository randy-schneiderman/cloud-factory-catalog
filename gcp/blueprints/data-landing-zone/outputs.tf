output "landing_storage" {
  description = "Name of the landing bucket."
  value       = module.landing.bucket
}

output "curated_storage" {
  description = "Name of the curated bucket."
  value       = module.curated.bucket
}

output "warehouse" {
  description = "The curated dataset, as projects/<project>/datasets/<dataset>."
  value       = "projects/${google_bigquery_dataset.curated.project}/datasets/${google_bigquery_dataset.curated.dataset_id}"
}
