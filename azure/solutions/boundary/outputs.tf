# A failed apply still writes the outputs it can work out. So these hold only when all that they rest
# on has an ID, and when it was all last applied from the module and the inputs of now. A run that
# fails leaves the outputs as they were: missing in a new boundary, or else those of the run before.

locals {
  # The module's own files too, so that no setting can be left out of this by mistake.
  claimed = sha256(jsonencode({
    module = { for file in fileset(path.module, "*.tf") : file => filesha256("${path.module}/${file}") }
    inputs = [var.boundary, var.deploy_subject, var.state_bucket, var.guardrails.audit_logs == "central" ? var.log_destination : null]
  }))

  # The account and the identity are not listed: the container and the credential cannot be without them.
  made = concat(
    [
      azurerm_federated_identity_credential.github.id,
      azurerm_management_lock.factory.id,
      azurerm_resource_group.factory.id,
      azurerm_role_assignment.deploy.id,
      azurerm_role_assignment.grants.id,
      azurerm_role_definition.deploy.id,
      azurerm_role_definition.search_index.id,
      azurerm_role_definition.subnet_join.id,
      azurerm_storage_container.state.id,
    ],
    values(azurerm_role_assignment.data)[*].id,
    azurerm_monitor_diagnostic_setting.audit[*].id,
  )

  complete = terraform_data.applied.output == local.claimed && alltrue([for id in local.made : id != ""])
}

# Built into Terraform, and nothing in the cloud. It takes the new hash only after all of these.
resource "terraform_data" "applied" {
  input = local.claimed

  depends_on = [
    azurerm_federated_identity_credential.github,
    azurerm_management_lock.factory,
    azurerm_monitor_diagnostic_setting.audit,
    azurerm_resource_group.factory,
    azurerm_role_assignment.data,
    azurerm_role_assignment.deploy,
    azurerm_role_assignment.grants,
    azurerm_role_definition.deploy,
    azurerm_role_definition.search_index,
    azurerm_role_definition.subnet_join,
    azurerm_storage_account.state,
    azurerm_storage_container.state,
    azurerm_user_assigned_identity.deploy,
    terraform_data.trusted,
    time_sleep.role_removed,
  ]
}

output "state" {
  description = "Where the team's apps keep their Terraform state."
  value = local.complete ? {
    storage_account = var.state_bucket
    bucket          = azurerm_storage_container.state.name
    prefix          = "apps/"
    resource_group  = azurerm_resource_group.factory.name
  } : null
}

output "deploy_identity" {
  description = "How the team's pipeline signs in: the client ID of the identity, and its tenant."
  value = local.complete ? {
    deploy_as = azurerm_user_assigned_identity.deploy.client_id
    auth      = "oidc"
    tenant_id = azurerm_user_assigned_identity.deploy.tenant_id
  } : null
}
