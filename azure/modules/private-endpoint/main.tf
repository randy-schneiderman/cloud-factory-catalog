resource "azurerm_private_endpoint" "this" {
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

  # The zone is the company's. Without its ID, the company's own automation registers the address.
  dynamic "private_dns_zone_group" {
    for_each = contains(keys(var.private_dns_zones), var.zone) ? [var.private_dns_zones[var.zone]] : []

    content {
      name                 = "default"
      private_dns_zone_ids = [private_dns_zone_group.value]
    }
  }
}
