output "private_ip" {
  description = "The endpoint's address on the company network."
  value       = one(concat(azurerm_private_endpoint.registered[*], azurerm_private_endpoint.unregistered[*])).private_service_connection[0].private_ip_address
}
