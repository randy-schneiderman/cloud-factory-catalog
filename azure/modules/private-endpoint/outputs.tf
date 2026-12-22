output "private_ip" {
  description = "The endpoint's address on the company network."
  value       = azurerm_private_endpoint.this.private_service_connection[0].private_ip_address
}
