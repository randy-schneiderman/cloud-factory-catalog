# The lock on the factory's group, and how one apply changes what is under it.
#
# Without the lock the deploy identity could change its own trust. So when something in the group has to
# change, Terraform follows the dependencies below, backwards and then forwards:
#
#   role removed, wait, lock removed, change, lock, wait, role given
#
# Whatever step fails, the lock is still on or the role is gone, and the next apply goes on from there.
# That needs each of these to be deleted before it is made again: no create_before_destroy.

# Replaced when what this module is given for the group changes.
resource "terraform_data" "trusted" {
  triggers_replace = {
    trust        = local.trust
    region       = var.boundary.region
    state_bucket = var.state_bucket
  }
}

# Nobody changes or deletes what is in the group while this is there, whatever role they have. The
# deploy identity cannot remove it. It must come after everything in the group, or that is refused.
#
# A change of the account or the container counts too: a new version of this module can make one, and the
# deploy identity can turn off the account's soft delete, which the next apply then puts right.
resource "azurerm_management_lock" "factory" {
  name       = "factory"
  scope      = azurerm_resource_group.factory.id
  lock_level = "ReadOnly"
  notes      = "Made by the cloud factory. It protects the Terraform state and the deploy identity."

  depends_on = [
    azurerm_federated_identity_credential.github,
    azurerm_storage_container.state,
  ]

  lifecycle {
    replace_triggered_by = [
      terraform_data.trusted,
      azurerm_storage_account.state,
      azurerm_storage_container.state,
    ]
  }
}

# Azure can take ten minutes to act on a role that was removed. A new lock needs a moment too.
resource "time_sleep" "role_removed" {
  create_duration  = "60s"
  destroy_duration = "10m"

  depends_on = [azurerm_management_lock.factory]

  lifecycle {
    replace_triggered_by = [azurerm_management_lock.factory]
  }
}
