locals {
  # The validations of app_subnet and subnet make sure that both exist and differ.
  subnets       = { for id in var.context.network.subnets : split("/", id)[10] => id }
  app_subnet_id = local.subnets[var.app_subnet]
  subnet_id     = var.subnet == null ? var.context.network.subnets[0] : local.subnets[var.subnet]

  environment = merge(var.variables, {
    # Azure's client libraries read this one. Without it they do not know which identity to use.
    AZURE_CLIENT_ID = module.identity.client_id
    DATABASE_HOST   = module.postgres.host
    DATABASE_NAME   = module.postgres.database
    DATABASE_USER   = module.identity_name.value
    DATABASE_AUTH   = "entra"
  })
}

module "group_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 90
}

# Also the database user, which PostgreSQL cuts after 63 characters.
module "identity_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 63
}

resource "azurerm_resource_group" "this" {
  name     = module.group_name.value
  location = var.context.boundary.region
  tags     = var.context.tags

  lifecycle {
    # Not a validation: item.yaml has the same rules for variables on every cloud.
    precondition {
      condition     = !contains(keys(var.variables), "AZURE_CLIENT_ID")
      error_message = "variables may not hold AZURE_CLIENT_ID: this item sets it to the app's own identity."
    }
  }
}

# The app's own identity. Its only right is on the database.
module "identity" {
  source = "../../modules/workload-identity"

  context        = var.context
  resource_group = azurerm_resource_group.this.name
  name           = module.identity_name.value
  grants         = {}
}

module "postgres" {
  source = "../../modules/postgres"

  context           = var.context
  resource_group    = azurerm_resource_group.this.name
  name              = var.name
  size              = var.size
  backup_days       = var.backup_days
  high_availability = var.high_availability
  admin             = { name = module.identity_name.value, principal_id = module.identity.principal_id }
  subnet_id         = local.subnet_id
  private_dns_zones = var.private_dns_zones
}

# It gets the database's name only once the app can sign in there, so the app starts last.
module "service" {
  source = "../../modules/container-service"

  context        = var.context
  resource_group = azurerm_resource_group.this.name
  name           = var.name
  image          = var.image
  port           = var.port
  health_path    = var.health_path
  size           = var.size
  variables      = local.environment
  identity_id    = module.identity.id
  app_subnet_id  = local.app_subnet_id
  network_id     = var.context.network.id
}
