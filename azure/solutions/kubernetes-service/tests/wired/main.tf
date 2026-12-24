# For the run wired_deployer: the solution as a module that makes the runner's identity wires it, such as
# a vm-backup's instance_identity. The object ID is known only once the identity is made.
variable "context" {
  type = any
}

resource "azurerm_user_assigned_identity" "runner" {
  name                = "acme-orders-dev-runner"
  resource_group_name = "acme-orders-dev-vm"
  location            = "eastus"
}

module "cluster" {
  source = "../.."

  context   = var.context
  deployers = [azurerm_user_assigned_identity.runner.principal_id]
}

output "cluster_name" {
  value = module.cluster.cluster_name
}
