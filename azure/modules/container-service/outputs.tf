output "url" {
  description = "Address of the app, which answers on the company network only."
  value       = "https://${azurerm_container_app.this.ingress[0].fqdn}"

  # Whoever waits for the address can also look it up.
  depends_on = [
    azurerm_private_dns_a_record.apps,
    azurerm_private_dns_zone_virtual_network_link.this,
  ]
}
