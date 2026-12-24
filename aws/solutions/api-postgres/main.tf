locals {
  # The names every cloud uses. DATABASE_SECRET names the secret; the app reads the password itself.
  variables = merge(var.variables, {
    DATABASE_HOST   = module.postgres.host
    DATABASE_NAME   = module.postgres.database
    DATABASE_USER   = module.postgres.user
    DATABASE_AUTH   = "secret"
    DATABASE_SECRET = module.postgres.secret_arn
  })

  statements = [{
    Effect   = "Allow"
    Action   = ["secretsmanager:GetSecretValue"]
    Resource = [module.postgres.secret_arn]
  }]
}

module "service" {
  source = "../../modules/container-service"

  context     = var.context
  name        = var.name
  image       = var.image
  port        = var.port
  health_path = var.health_path
  size        = var.size
  variables   = local.variables
  statements  = local.statements

  certificate_arn = var.certificate_arn
  hostname        = var.hostname
  client_cidrs    = var.client_cidrs
}

module "postgres" {
  source = "../../modules/postgres"

  context                  = var.context
  name                     = var.name
  size                     = var.size
  backup_days              = var.backup_days
  high_availability        = var.high_availability
  client_security_group_id = module.service.security_group_id
}
