output "url" {
  description = "Address of the service, which answers on the company network only."
  value       = google_cloud_run_v2_service.this.uri
}
