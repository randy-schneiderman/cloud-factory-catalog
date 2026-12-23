output "url" {
  description = "Address of the service, which answers on the company network only."
  value       = google_cloud_run_v2_service.this.uri
}

output "built" {
  description = "What the service was made with, so that the tests of a solution see that each setting arrives."
  value = {
    callers         = sort([for grant in google_cloud_run_v2_service_iam_member.caller : grant.member])
    cpu             = google_cloud_run_v2_service.this.template[0].containers[0].resources[0].limits.cpu
    health_path     = google_cloud_run_v2_service.this.template[0].containers[0].startup_probe[0].http_get[0].path
    image           = google_cloud_run_v2_service.this.template[0].containers[0].image
    memory          = google_cloud_run_v2_service.this.template[0].containers[0].resources[0].limits.memory
    name            = google_cloud_run_v2_service.this.name
    port            = google_cloud_run_v2_service.this.template[0].containers[0].ports[0].container_port
    service_account = google_cloud_run_v2_service.this.template[0].service_account
    subnet_id       = google_cloud_run_v2_service.this.template[0].vpc_access[0].network_interfaces[0].subnetwork
    variables       = { for entry in google_cloud_run_v2_service.this.template[0].containers[0].env : entry.name => entry.value }
  }
}
