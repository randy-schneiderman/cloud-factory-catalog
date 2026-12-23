# People read, and never write.

locals {
  roles = {
    reader         = "Reader"
    auditor        = "Security Reader"
    billing_reader = "Cost Management Reader"
  }
}

resource "azurerm_role_assignment" "access" {
  for_each = { for grant in var.access : "${grant.role}/${grant.group_id}" => grant }

  scope                = local.subscription
  role_definition_name = local.roles[each.value.role]
  principal_id         = each.value.group_id
  principal_type       = "Group"

  depends_on = [time_sleep.placed]
}
