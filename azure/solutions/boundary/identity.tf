# What the team's pipeline runs as. It has no key: GitHub's token for the one subject is its sign-in.
resource "azurerm_user_assigned_identity" "deploy" {
  name                = "factory-deploy"
  resource_group_name = azurerm_resource_group.factory.name
  location            = var.boundary.region
  tags                = var.tags

  lifecycle {
    ignore_changes = [tags]
  }
}

locals {
  trust = {
    issuer   = "https://token.actions.githubusercontent.com"
    audience = ["api://AzureADTokenExchange"]
    subject  = var.deploy_subject
  }
}

resource "azurerm_federated_identity_credential" "github" {
  name                      = "github"
  user_assigned_identity_id = azurerm_user_assigned_identity.deploy.id
  issuer                    = local.trust.issuer
  audience                  = local.trust.audience
  subject                   = local.trust.subject
}
