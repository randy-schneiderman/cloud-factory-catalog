locals {
  top = var.starting_point == "existing" ? var.org.parent_id : var.org.root_id

  # Every listed place and every place above one.
  paths = toset(flatten([for path in var.hierarchy :
  [for depth in range(length(split("/", path))) : join("/", slice(split("/", path), 0, depth + 1))]]))

  names = { for path in local.paths : path => "${var.company}-${replace(path, "/", "-")}" }

  groups = merge(azurerm_management_group.level1, azurerm_management_group.level2,
    azurerm_management_group.level3, azurerm_management_group.level4,
  azurerm_management_group.level5)
}

# A place removed or renamed in the company spec stops the plan (prevent_destroy), before any
# policy on it is removed. subscription_ids is left to `account`, which places subscriptions:
# without ignore_changes a later apply could move them out again.
resource "azurerm_management_group" "level1" {
  for_each = toset([for path in local.paths : path if length(split("/", path)) == 1])

  name                       = local.names[each.key]
  display_name               = each.key
  parent_management_group_id = local.top

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [subscription_ids]
  }
}

resource "azurerm_management_group" "level2" {
  for_each = toset([for path in local.paths : path if length(split("/", path)) == 2])

  name                       = local.names[each.key]
  display_name               = basename(each.key)
  parent_management_group_id = azurerm_management_group.level1[dirname(each.key)].id

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [subscription_ids]
  }
}

resource "azurerm_management_group" "level3" {
  for_each = toset([for path in local.paths : path if length(split("/", path)) == 3])

  name                       = local.names[each.key]
  display_name               = basename(each.key)
  parent_management_group_id = azurerm_management_group.level2[dirname(each.key)].id

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [subscription_ids]
  }
}

resource "azurerm_management_group" "level4" {
  for_each = toset([for path in local.paths : path if length(split("/", path)) == 4])

  name                       = local.names[each.key]
  display_name               = basename(each.key)
  parent_management_group_id = azurerm_management_group.level3[dirname(each.key)].id

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [subscription_ids]
  }
}

resource "azurerm_management_group" "level5" {
  for_each = toset([for path in local.paths : path if length(split("/", path)) == 5])

  name                       = local.names[each.key]
  display_name               = basename(each.key)
  parent_management_group_id = azurerm_management_group.level4[dirname(each.key)].id

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [subscription_ids]
  }
}
