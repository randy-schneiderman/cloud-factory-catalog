# People read, and never write.

locals {
  roles = {
    reader         = "Reader"
    auditor        = "Security Reader"
    billing_reader = "Cost Management Reader"
  }
}

resource "azurerm_role_assignment" "access" {
  # Azure returns IDs in lower case, and another case would show as a change.
  for_each = { for grant in distinct([for grant in var.access : merge(grant, { group_id = lower(grant.group_id) })]) :
    "${grant.role}/${grant.group_id}" => grant
  }

  scope                = local.subscription
  role_definition_name = local.roles[each.value.role]
  principal_id         = each.value.group_id
  principal_type       = "Group"

  depends_on = [time_sleep.placed]
}
