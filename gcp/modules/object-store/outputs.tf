output "bucket" {
  description = "Name of the bucket."
  value       = google_storage_bucket.this.name
  # So that nothing is put in the bucket, or granted on it, before the project's viewers are off it.
  depends_on = [google_storage_bucket_iam_binding.no_legacy_readers]
}

output "url" {
  description = "gs:// URL of the bucket."
  value       = "gs://${google_storage_bucket.this.name}"
  depends_on  = [google_storage_bucket_iam_binding.no_legacy_readers]
}
