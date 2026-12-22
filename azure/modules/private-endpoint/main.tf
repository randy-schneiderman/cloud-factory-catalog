# There are two of these because `ignore_changes` cannot depend on a variable. Exactly one exists.
locals {
  registered = contains(keys(var.private_dns_zones), var.zone)
}

# A zone was given: the endpoint registers its address there.
resource "azurerm_private_endpoint" "registered" {
  count = local.registered ? 1 : 0

  name                = var.name
  resource_group_name = var.resource_group
  location            = var.context.boundary.region
  tags                = var.context.tags
  subnet_id           = var.subnet_id

  private_service_connection {
    name                           = var.name
    private_connection_resource_id = var.target_id
    subresource_names              = [var.subresource]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = [var.private_dns_zones[var.zone]]
  }
}

# No zone was given: the company's own automation registers the address.
resource "azurerm_private_endpoint" "unregistered" {
  count = local.registered ? 0 : 1

  name                = var.name
  resource_group_name = var.resource_group
  location            = var.context.boundary.region
  tags                = var.context.tags
  subnet_id           = var.subnet_id

  private_service_connection {
    name                           = var.name
    private_connection_resource_id = var.target_id
    subresource_names              = [var.subresource]
    is_manual_connection           = false
  }

  lifecycle {
    # Azure Policy adds the zone group. Without this, the next apply would remove it.
    ignore_changes = [private_dns_zone_group]
  }

  # Both have the same name in Azure, so on a switch the old one must be gone before the new one
  # is made. This orders that in both directions.
  depends_on = [azurerm_private_endpoint.registered]
}
