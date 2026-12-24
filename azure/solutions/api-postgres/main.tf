locals {
  # The validations of app_subnet and subnet make sure that both exist and differ.
  subnets       = { for id in var.context.network.subnets : split("/", id)[10] => id }
  app_subnet_id = local.subnets[var.app_subnet]
  subnet_id     = var.subnet == null ? var.context.network.subnets[0] : local.subnets[var.subnet]

  # A registry's resource ID holds its subscription and its name. The host name is taken from the image,
  # since Azure can add a hash to it.
  image_host     = split("/", var.image)[0]
  registry_name  = var.registry == null ? "" : lower(split("/", var.registry)[8])
  registry_is_in = var.registry == null ? false : lower(split("/", var.registry)[2]) == lower(var.context.boundary.cloud_id)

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

    # Otherwise the app would send a token of its identity to a host that is not the registry.
    precondition {
      condition     = var.registry == null || can(regex("^${local.registry_name}(-[a-z0-9]+)?[.]azurecr[.]io/.", var.image))
      error_message = "image must be in the registry given: with registry, it starts with ${local.registry_name}.azurecr.io/, or with the longer name Azure shows as the registry's login server."
    }
  }
}

# The app's own identity. Its only rights are on the database and on the registry it pulls from. The
# deploy identity can grant nothing outside the boundary's subscription: there the registry's owner does.
module "identity" {
  source = "../../modules/workload-identity"

  context        = var.context
  resource_group = azurerm_resource_group.this.name
  name           = module.identity_name.value
  grants         = local.registry_is_in ? { registry = { scope = var.registry, role = "AcrPull" } } : {}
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

# A new grant of AcrPull takes minutes to work, and an app that fails to pull its image is not made.
resource "time_sleep" "pull_right" {
  count = local.registry_is_in ? 1 : 0

  create_duration = "2m"

  # What makes the grant anew makes the wait anew.
  triggers = {
    scope        = var.registry
    principal_id = module.identity.principal_id
  }

  depends_on = [module.identity]
}

# It gets the database's name only once the app can sign in there, so the app starts last.
module "service" {
  source = "../../modules/container-service"

  context         = var.context
  resource_group  = azurerm_resource_group.this.name
  name            = var.name
  image           = var.image
  registry_server = var.registry == null ? null : local.image_host
  port            = var.port
  health_path     = var.health_path
  size            = var.size
  variables       = local.environment
  identity_id     = module.identity.id
  app_subnet_id   = local.app_subnet_id
  network_id      = var.context.network.id

  # The app cannot start before its identity may pull the image.
  depends_on = [module.identity, time_sleep.pull_right]
}
