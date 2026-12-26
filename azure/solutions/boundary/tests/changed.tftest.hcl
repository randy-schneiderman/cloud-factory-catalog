# A changed subject, against what the first run made. An override only counts when a resource is made,
# so the ID "made again" tells which were replaced.

mock_provider "azurerm" {
  source = "../../mocks"
}

mock_provider "time" {}

variables {
  boundary = {
    id       = "acme-orders-dev"
    app      = "orders"
    env      = "dev"
    region   = "eastus"
    place    = "workloads/nonprod"
    cloud_id = "33333333-3333-3333-3333-333333333333"
  }
  deploy_subject = "repo:acme@1234567/orders@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted"
  guardrails = {
    allowed_regions    = ["eastus"]
    public_ip          = "denied"
    public_storage     = "denied"
    identity_keys      = "denied"
    encryption_at_rest = "required"
    audit_logs         = "central"
    required_tags      = ["app", "owner", "environment", "cost_center"]
  }
  log_destination = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/audit/providers/Microsoft.Storage/storageAccounts/acmeauditlogs"
  tags            = { app = "orders", owner = "team-orders", environment = "dev", cost_center = "cc-1" }
  network = {
    id      = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev"
    subnets = ["/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/apps"]
  }
  state_bucket = "acmeordersdev6c353f"
}

run "before" {
  assert {
    condition     = time_sleep.role_removed.id != "made again" && azurerm_role_assignment.deploy.id != "made again" && azurerm_management_lock.factory.id != "made again" && azurerm_role_assignment.grants.id != "made again" && azurerm_role_assignment.data["Storage Blob Data Contributor"].id != "made again"
    error_message = "the first run has IDs of its own"
  }
}

run "same_again" {
  override_resource {
    target = time_sleep.role_removed
    values = { id = "made again" }
  }

  override_resource {
    target = azurerm_role_assignment.deploy
    values = { id = "made again" }
  }

  override_resource {
    target = azurerm_management_lock.factory
    values = { id = "made again" }
  }

  override_resource {
    target = azurerm_role_assignment.grants
    values = { id = "made again" }
  }

  override_resource {
    target = azurerm_role_assignment.data["Storage Blob Data Contributor"]
    values = { id = "made again" }
  }

  assert {
    condition     = time_sleep.role_removed.id != "made again" && azurerm_role_assignment.deploy.id != "made again" && azurerm_management_lock.factory.id != "made again" && azurerm_role_assignment.grants.id != "made again" && azurerm_role_assignment.data["Storage Blob Data Contributor"].id != "made again"
    error_message = "a run without a change must not take the role or the lock away"
  }
}

# The setting is on the subscription, not in the locked group.
run "new_destination" {
  variables {
    log_destination = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/audit/providers/Microsoft.Storage/storageAccounts/acmeauditlogs2"
  }

  override_resource {
    target = time_sleep.role_removed
    values = { id = "made again" }
  }

  override_resource {
    target = azurerm_role_assignment.deploy
    values = { id = "made again" }
  }

  override_resource {
    target = azurerm_management_lock.factory
    values = { id = "made again" }
  }

  override_resource {
    target = azurerm_role_assignment.grants
    values = { id = "made again" }
  }

  override_resource {
    target = azurerm_role_assignment.data["Storage Blob Data Contributor"]
    values = { id = "made again" }
  }

  assert {
    condition     = azurerm_monitor_diagnostic_setting.audit[0].storage_account_id == var.log_destination
    error_message = "a new destination must reach the setting that is there"
  }

  assert {
    condition     = time_sleep.role_removed.id != "made again" && azurerm_role_assignment.deploy.id != "made again" && azurerm_management_lock.factory.id != "made again" && azurerm_role_assignment.grants.id != "made again" && azurerm_role_assignment.data["Storage Blob Data Contributor"].id != "made again"
    error_message = "a new destination must not take the role or the lock away"
  }
}

run "changed" {
  variables {
    deploy_subject = "repo:acme@1234567/orders@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.3.0:runner_environment:github-hosted"
  }

  override_resource {
    target = time_sleep.role_removed
    values = { id = "made again" }
  }

  override_resource {
    target = azurerm_role_assignment.deploy
    values = { id = "made again" }
  }

  override_resource {
    target = azurerm_management_lock.factory
    values = { id = "made again" }
  }

  override_resource {
    target = azurerm_role_assignment.grants
    values = { id = "made again" }
  }

  override_resource {
    target = azurerm_role_assignment.data["Storage Blob Data Contributor"]
    values = { id = "made again" }
  }

  assert {
    condition     = azurerm_federated_identity_credential.github.subject == var.deploy_subject
    error_message = "the new subject must be trusted"
  }

  assert {
    condition     = time_sleep.role_removed.id == "made again" && azurerm_role_assignment.deploy.id == "made again" && azurerm_management_lock.factory.id == "made again"
    error_message = "the role, the wait and the lock must be made again"
  }

  assert {
    condition     = azurerm_role_assignment.grants.id != "made again" && azurerm_role_assignment.data["Storage Blob Data Contributor"].id != "made again"
    error_message = "the other roles stay"
  }

  assert {
    condition     = output.state != null && output.deploy_identity != null
    error_message = "the boundary is handed on"
  }
}
