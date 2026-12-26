# An apply that failed part way must not hand the boundary on. The missing ID stands for a resource
# that was not made. Each run has a state of its own, since an ID is only given at creation.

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

run "complete" {
  state_key = "complete"

  assert {
    condition     = output.state != null && output.deploy_identity != null
    error_message = "with everything made the boundary is handed on"
  }

  assert {
    condition     = terraform_data.applied.input == sha256(jsonencode({ module = { for file in fileset(path.module, "*.tf") : file => filesha256("${path.module}/${file}") }, inputs = [var.boundary, var.deploy_subject, var.state_bucket, var.log_destination] }))
    error_message = "the hash must cover the module, its inputs and the destination of the logs"
  }
}

run "audit_missing" {
  state_key = "audit_missing"

  override_resource {
    target = azurerm_monitor_diagnostic_setting.audit
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "group_missing" {
  state_key = "group_missing"

  override_resource {
    target = azurerm_resource_group.factory
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "container_missing" {
  state_key = "container_missing"

  override_resource {
    target = azurerm_storage_container.state
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "trust_missing" {
  state_key = "trust_missing"

  override_resource {
    target = azurerm_federated_identity_credential.github
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "lock_missing" {
  state_key = "lock_missing"

  override_resource {
    target = azurerm_management_lock.factory
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "role_missing" {
  state_key = "role_missing"

  override_resource {
    target = azurerm_role_assignment.deploy
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "grants_missing" {
  state_key = "grants_missing"

  override_resource {
    target = azurerm_role_assignment.grants
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "data_role_missing" {
  state_key = "data_role_missing"

  override_resource {
    target = azurerm_role_assignment.data["Storage Queue Data Contributor"]
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "join_role_missing" {
  state_key = "join_role_missing"

  override_resource {
    target = azurerm_role_definition.subnet_join
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "search_role_missing" {
  state_key = "search_role_missing"

  override_resource {
    target = azurerm_role_definition.search_index
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "deploy_role_missing" {
  state_key = "deploy_role_missing"

  override_resource {
    target = azurerm_role_definition.deploy
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

# What was last applied in full differs from what the outputs would now claim.
run "earlier_settings_applied" {
  state_key = "earlier_settings_applied"

  override_resource {
    target = terraform_data.applied
    values = { output = "the hash of earlier settings" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}
