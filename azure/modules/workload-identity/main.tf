resource "azurerm_user_assigned_identity" "this" {
  name                = var.name
  resource_group_name = var.resource_group
  location            = var.context.boundary.region
  tags                = var.context.tags

  lifecycle {
    # Names with this start are the factory's own, and no app may take one.
    precondition {
      condition     = !startswith(lower(var.name), "factory")
      error_message = "name must not start with factory."
    }
  }
}

resource "azurerm_role_assignment" "this" {
  for_each = var.grants

  scope                = each.value.scope
  role_definition_name = each.value.role
  principal_id         = azurerm_user_assigned_identity.this.principal_id
  # A new identity is not known everywhere at once. Saying what it is avoids that lookup.
  principal_type = "ServicePrincipal"
}
