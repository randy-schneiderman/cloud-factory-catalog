output "id" {
  description = "Resource ID of the identity."
  value       = azurerm_user_assigned_identity.this.id
}

output "client_id" {
  description = "Client ID the workload signs in with."
  value       = azurerm_user_assigned_identity.this.client_id
}

output "principal_id" {
  description = "Object ID that roles are granted to."
  value       = azurerm_user_assigned_identity.this.principal_id
}

# Read from the role assignments, so that a caller can assert what its identity was really given.
output "grants" {
  description = "The roles given here: each label of `grants` with its `scope` and `role`."
  value       = { for key, grant in azurerm_role_assignment.this : key => { scope = grant.scope, role = grant.role_definition_name } }
}
