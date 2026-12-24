output "host" {
  description = "Name of the server, which leads to its private address on the company network. The port is 5432."
  value       = azurerm_postgresql_flexible_server.this.fqdn

  # Whoever waits for the name gets a database it can reach and sign in to.
  depends_on = [
    azurerm_postgresql_flexible_server_active_directory_administrator.app,
    module.endpoint,
  ]
}

output "database" {
  description = "Name of the database, which Azure makes with the server."
  # Not a database of our own: Terraform would delete that one, with its data, before the account's
  # policy refuses to delete the server.
  value = "postgres"
}
