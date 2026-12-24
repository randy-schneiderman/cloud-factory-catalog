# An apply that failed part way must not hand the subscription on. The missing ID stands for a
# resource that was not made. Each run has a state of its own, since an ID is only given at creation.

mock_provider "azurerm" {
  source = "../../mocks"
}

mock_provider "time" {}

variables {
  boundary = {
    id          = "acme-orders-dev"
    app         = "orders"
    env         = "dev"
    region      = "eastus"
    place       = "workloads/nonprod"
    place_id    = "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
    existing_id = null
    email       = null
  }
  access = []
  org = {
    root_id    = "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000000"
    billing_id = "/providers/Microsoft.Billing/billingAccounts/1234567/enrollmentAccounts/7654321"
  }
  guardrails = {
    allowed_regions    = ["westus3", "eastus"]
    public_ip          = "denied"
    public_storage     = "denied"
    identity_keys      = "denied"
    encryption_at_rest = "required"
    audit_logs         = "central"
    required_tags      = ["app", "owner"]
  }
  log_destination = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/audit/providers/Microsoft.Storage/storageAccounts/acmeauditlogs"
  tags            = { app = "orders", owner = "team-orders", environment = "dev", cost_center = "cc-1" }
  network         = null
}

run "complete" {
  state_key = "complete"

  assert {
    condition     = output.cloud_id == "33333333-3333-3333-3333-333333333333" && output.enforced_by != null
    error_message = "with everything made the subscription is handed on"
  }

  assert {
    condition     = terraform_data.applied.input == sha256(jsonencode({ policies = local.policies, own_rule = azurerm_policy_definition.own.policy_rule, keep_rule = azurerm_policy_definition.keep.policy_rule, keep_inside_rule = azurerm_policy_definition.keep_inside.policy_rule, log_destination = azurerm_monitor_diagnostic_setting.audit[0].storage_account_id }))
    error_message = "the hash must cover every policy, our own rules, the rules that keep data and the destination of the logs"
  }
}

run "not_placed" {
  state_key = "not_placed"

  override_resource {
    target = azurerm_management_group_subscription_association.this
    values = { id = "" }
  }

  assert {
    condition     = output.cloud_id == null && output.enforced_by == null
    error_message = "the subscription must not be handed on"
  }
}

run "policy_missing" {
  state_key = "policy_missing"

  override_resource {
    target = azurerm_subscription_policy_assignment.guardrail["regions"]
    values = { id = "" }
  }

  assert {
    condition     = output.cloud_id == null && output.enforced_by == null
    error_message = "the subscription must not be handed on"
  }
}

run "own_rules_missing" {
  state_key = "own_rules_missing"

  override_resource {
    target = azurerm_subscription_policy_assignment.own
    values = { id = "" }
  }

  assert {
    condition     = output.cloud_id == null && output.enforced_by == null
    error_message = "the subscription must not be handed on"
  }
}

run "keep_missing" {
  state_key = "keep_missing"

  override_resource {
    target = azurerm_subscription_policy_assignment.keep
    values = { id = "" }
  }

  assert {
    condition     = output.cloud_id == null && output.enforced_by == null
    error_message = "the subscription must not be handed on"
  }
}

run "keep_inside_missing" {
  state_key = "keep_inside_missing"

  override_resource {
    target = azurerm_subscription_policy_assignment.keep_inside
    values = { id = "" }
  }

  assert {
    condition     = output.cloud_id == null && output.enforced_by == null
    error_message = "the subscription must not be handed on"
  }
}

run "audit_missing" {
  state_key = "audit_missing"

  override_resource {
    target = azurerm_monitor_diagnostic_setting.audit
    values = { id = "" }
  }

  assert {
    condition     = output.cloud_id == null && output.enforced_by == null
    error_message = "the subscription must not be handed on"
  }
}

# What was last applied in full differs from what the outputs would now claim.
run "earlier_guardrails_applied" {
  state_key = "earlier_guardrails_applied"

  override_resource {
    target = terraform_data.applied
    values = { output = "the hash of earlier guardrails" }
  }

  assert {
    condition     = output.cloud_id == null && output.enforced_by == null
    error_message = "the subscription must not be handed on"
  }
}

run "earlier_guardrails_applied_supplied" {
  state_key = "earlier_guardrails_applied_supplied"

  variables {
    boundary = {
      id          = "acme-orders-dev"
      app         = "orders"
      env         = "dev"
      region      = "eastus"
      place       = "workloads/nonprod"
      place_id    = "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
      existing_id = "99999999-0000-0000-0000-00000000000a"
      email       = null
    }
  }

  override_resource {
    target = terraform_data.applied
    values = { output = "the hash of earlier guardrails" }
  }

  assert {
    condition     = output.cloud_id == null && output.enforced_by == null
    error_message = "a supplied subscription must not be handed on either"
  }
}
