data "azurerm_client_config" "current" {}

# Server names are unique in all of Azure and hold at most 63 lower-case letters, digits and hyphens.
# Seven are a hyphen and a hash of the subscription ID.
module "name" {
  source = "../names"

  pattern    = lower(var.context.naming.pattern)
  name       = lower(var.name)
  max_length = 56
}

locals {
  server_name = "${module.name.value}-${substr(sha256(lower(var.context.boundary.cloud_id)), 0, 6)}"

  skus = {
    small  = "B_Standard_B2s"
    medium = "GP_Standard_D2ds_v5"
    large  = "GP_Standard_D4ds_v5"
  }
}

resource "azurerm_postgresql_flexible_server" "this" {
  name                = local.server_name
  resource_group_name = var.resource_group
  location            = var.context.boundary.region
  tags                = var.context.tags

  version  = "17"
  sku_name = local.skus[var.size]

  public_network_access_enabled = false

  # Entra ID only: no password is set, and none would be accepted.
  authentication {
    active_directory_auth_enabled = true
    password_auth_enabled         = false
    tenant_id                     = data.azurerm_client_config.current.tenant_id
  }

  # The size it starts with. Azure adds more when it is nearly full.
  storage_mb        = 32768
  auto_grow_enabled = true

  backup_retention_days = var.backup_days
  # Copies in the paired region could be outside allowed_regions.
  geo_redundant_backup_enabled = false

  # So that the server is deleted before the identity that signs in to it. When the account's policy
  # refuses that, the run stops with the identity kept. PostgreSQL ties its users to the identity's
  # object ID, so a new identity of the same name might not get at the data.
  depends_on = [var.admin]

  dynamic "high_availability" {
    for_each = var.high_availability ? ["ZoneRedundant"] : []
    content {
      mode = high_availability.value
    }
  }

  lifecycle {
    # Stops a change that would replace the server, such as another name. It does not stop taking the
    # whole item out of the app spec: this block is then gone too. The account's policy refuses to
    # delete the server then. See the README.
    prevent_destroy = true

    ignore_changes = [
      # Azure grows it. Going back to the starting size would replace the server, and with it the data.
      storage_mb,
      # Azure picks the zones, and swaps them when the standby takes over.
      zone,
      high_availability[0].standby_availability_zone,
    ]
  }
}

# This is Azure's default. Set here so that a change by hand is put back.
resource "azurerm_postgresql_flexible_server_configuration" "tls" {
  name      = "require_secure_transport"
  server_id = azurerm_postgresql_flexible_server.this.id
  value     = "on"
}

# PostgreSQL logs the text of a failed statement, and its DETAIL lines can quote a row. Both could take
# private data to whoever reads the log.
resource "azurerm_postgresql_flexible_server_configuration" "log" {
  for_each = {
    log_min_error_statement = "panic"
    log_error_verbosity     = "terse"
  }

  name      = each.key
  server_id = azurerm_postgresql_flexible_server.this.id
  value     = each.value
}

resource "azurerm_postgresql_flexible_server_active_directory_administrator" "app" {
  server_name         = azurerm_postgresql_flexible_server.this.name
  resource_group_name = var.resource_group
  tenant_id           = data.azurerm_client_config.current.tenant_id
  object_id           = var.admin.principal_id
  principal_name      = var.admin.name
  principal_type      = "ServicePrincipal"
}

module "endpoint" {
  source = "../private-endpoint"

  context           = var.context
  resource_group    = var.resource_group
  name              = local.server_name
  target_id         = azurerm_postgresql_flexible_server.this.id
  subresource       = "postgresqlServer"
  zone              = "privatelink.postgres.database.azure.com"
  subnet_id         = var.subnet_id
  private_dns_zones = var.private_dns_zones

  # A server takes one change at a time, and the provider orders all but this one.
  depends_on = [
    azurerm_postgresql_flexible_server_active_directory_administrator.app,
    azurerm_postgresql_flexible_server_configuration.tls,
    azurerm_postgresql_flexible_server_configuration.log,
  ]
}
