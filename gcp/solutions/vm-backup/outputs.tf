output "instance_id" {
  description = "The VM, as projects/<project>/zones/<zone>/instances/<name>."
  value       = google_compute_instance.this.id
}

output "private_ip" {
  description = "Internal address of the VM."
  value       = google_compute_instance.this.network_interface[0].network_ip
}

output "instance_identity" {
  description = "Email of the service account the VM runs as."
  value       = module.identity.email
}
