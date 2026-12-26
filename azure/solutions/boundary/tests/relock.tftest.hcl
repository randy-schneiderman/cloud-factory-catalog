# The role goes and the wait runs also when it is not the changed trust that replaces the lock. As in
# changed.tftest.hcl, an ID "made again" tells that a resource was replaced.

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

# The lock is missing: Terraform only creates it, which replaces nothing.
run "lock_missing_before" {
  state_key = "lock_missing"

  module {
    source = "./tests/unlocked"
  }
}

run "lock_missing" {
  state_key = "lock_missing"

  override_resource {
    target = time_sleep.role_removed
    values = { id = "made again" }
  }

  assert {
    condition     = time_sleep.role_removed.id == "made again"
    error_message = "a missing lock must not skip removing the role and waiting"
  }
}

# A lock that is replaced for another reason, such as a tainted one.
run "lock_replaced_before" {
  state_key = "lock_replaced"
}

run "lock_replaced" {
  state_key = "lock_replaced"

  plan_options {
    replace = [azurerm_management_lock.factory]
  }

  override_resource {
    target = time_sleep.role_removed
    values = { id = "made again" }
  }

  override_resource {
    target = azurerm_role_assignment.deploy
    values = { id = "made again" }
  }

  assert {
    condition     = time_sleep.role_removed.id == "made again" && azurerm_role_assignment.deploy.id == "made again"
    error_message = "replacing the lock must remove the role and wait"
  }
}
