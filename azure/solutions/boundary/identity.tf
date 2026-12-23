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

resource "azurerm_federated_identity_credential" "github" {
  name                      = "github"
  user_assigned_identity_id = azurerm_user_assigned_identity.deploy.id
  issuer                    = "https://token.actions.githubusercontent.com"
  audience                  = ["api://AzureADTokenExchange"]
  subject                   = var.deploy_subject
}

# Nobody changes or deletes what is in the group while this is there, whatever role they have. The
# deploy identity cannot remove it. It must come after everything in the group, or that is refused.
# Its name and notes stay as they are: a change would take the lock off for a moment.
resource "azurerm_management_lock" "factory" {
  name       = "factory"
  scope      = azurerm_resource_group.factory.id
  lock_level = "ReadOnly"
  notes      = "Made by the cloud factory. It protects the Terraform state and the deploy identity."

  depends_on = [
    azurerm_federated_identity_credential.github,
    azurerm_storage_container.state,
  ]
}
