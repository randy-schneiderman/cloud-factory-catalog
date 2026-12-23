locals {
  # The validations of context and subnet make sure that there is one.
  subnet_id = [for subnet in var.context.network.subnets : subnet
    if split("/", subnet)[3] == var.context.boundary.region
  && (var.subnet == null || split("/", subnet)[5] == var.subnet)][0]

  environment = merge(var.variables, {
    DATABASE_HOST = module.postgres.host
    DATABASE_NAME = module.postgres.database
    DATABASE_USER = module.postgres.user
    DATABASE_AUTH = "iam"
  })
}

# The app's own service account. The postgres module lets it sign in to databases; it has no other
# right.
module "identity" {
  source  = "../../modules/workload-identity"
  context = var.context
  name    = var.name
}

module "postgres" {
  source            = "../../modules/postgres"
  context           = var.context
  name              = var.name
  size              = var.size
  backup_days       = var.backup_days
  high_availability = var.high_availability
  client            = { email = module.identity.email }
  subnet_id         = local.subnet_id
}

# It gets the database's address only once the app can sign in there, so it starts last.
module "service" {
  source          = "../../modules/container-service"
  context         = var.context
  name            = var.name
  image           = var.image
  port            = var.port
  health_path     = var.health_path
  size            = var.size
  variables       = local.environment
  service_account = module.identity.email
  subnet_id       = local.subnet_id
  callers         = var.callers
}
