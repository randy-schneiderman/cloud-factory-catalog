# The subscription, the people who may read it, and its audit logs.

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
  access = [
    { group_id = "aaaaaaaa-0000-0000-0000-000000000001", role = "auditor" },
    { group_id = "aaaaaaaa-0000-0000-0000-000000000002", role = "billing_reader" },
    { group_id = "aaaaaaaa-0000-0000-0000-000000000003", role = "reader" },
    { group_id = "aaaaaaaa-0000-0000-0000-000000000004", role = "reader" },
  ]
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

run "created" {

  assert {
    condition     = length(azurerm_subscription.this) == 1 && azurerm_subscription.this[0].subscription_name == "acme-orders-dev" && azurerm_subscription.this[0].alias == "acme-orders-dev"
    error_message = "one subscription, named after the boundary, with an alias that a second try would meet again"
  }

  assert {
    condition     = azurerm_subscription.this[0].billing_scope_id == "/providers/Microsoft.Billing/billingAccounts/1234567/enrollmentAccounts/7654321"
    error_message = "it must be paid by org.billing_id"
  }

  assert {
    condition     = azurerm_subscription.this[0].tags == tomap({ app = "orders", owner = "team-orders", environment = "dev", cost_center = "cc-1" })
    error_message = "it must carry the boundary's tags"
  }

  assert {
    condition     = azurerm_management_group_subscription_association.this.subscription_id == "/subscriptions/33333333-3333-3333-3333-333333333333" && azurerm_management_group_subscription_association.this.management_group_id == "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
    error_message = "it must be placed in the boundary's place"
  }

  assert {
    condition     = time_sleep.placed.create_duration == "60s"
    error_message = "a new subscription needs a minute before anything is assigned to it"
  }

  assert {
    condition     = output.cloud_id == "33333333-3333-3333-3333-333333333333" && output.admin_role == null
    error_message = "cloud_id is the subscription's ID, not its alias, and azure has no admin role"
  }
}

run "customer_agreement" {

  variables {
    org = {
      root_id    = "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000000"
      billing_id = "/providers/Microsoft.Billing/billingAccounts/a1b2:c3d4_2019-05-31/billingProfiles/AAAA-BBBB/invoiceSections/CCCC-DDDD"
    }
  }

  assert {
    condition     = azurerm_subscription.this[0].billing_scope_id == var.org.billing_id
    error_message = "a Microsoft Customer Agreement's invoice section is a billing scope too"
  }
}

# The mocks give a created subscription another ID. No billing scope is needed.
run "supplied" {
  state_key = "supplied"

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
    org = {
      root_id    = "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000000"
      billing_id = "none"
    }
  }

  assert {
    condition     = length(azurerm_subscription.this) == 0
    error_message = "a supplied subscription must not be managed: destroying it would cancel it"
  }

  assert {
    condition     = azurerm_management_group_subscription_association.this.subscription_id == "/subscriptions/99999999-0000-0000-0000-00000000000a" && azurerm_management_group_subscription_association.this.management_group_id == "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
    error_message = "the supplied one must be placed"
  }

  assert {
    condition     = output.cloud_id == "99999999-0000-0000-0000-00000000000a"
    error_message = "cloud_id must be existing_id"
  }

  assert {
    condition     = alltrue([for assignment in concat(values(azurerm_subscription_policy_assignment.guardrail), [azurerm_subscription_policy_assignment.own, azurerm_subscription_policy_assignment.keep, azurerm_subscription_policy_assignment.keep_inside]) : assignment.subscription_id == "/subscriptions/99999999-0000-0000-0000-00000000000a"])
    error_message = "the supplied one gets every guardrail"
  }

  assert {
    condition     = alltrue([for grant in azurerm_role_assignment.access : grant.scope == "/subscriptions/99999999-0000-0000-0000-00000000000a"]) && azurerm_monitor_diagnostic_setting.audit[0].target_resource_id == "/subscriptions/99999999-0000-0000-0000-00000000000a"
    error_message = "the supplied one gets the read access and the audit logs"
  }
}

run "supplied_upper_case" {
  state_key = "supplied_upper_case"

  variables {
    boundary = {
      id          = "acme-orders-dev"
      app         = "orders"
      env         = "dev"
      region      = "eastus"
      place       = "workloads/nonprod"
      place_id    = "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
      existing_id = "99999999-0000-0000-0000-00000000000A"
      email       = null
    }
  }

  assert {
    condition     = output.cloud_id == "99999999-0000-0000-0000-00000000000A" && azurerm_management_group_subscription_association.this.subscription_id == "/subscriptions/99999999-0000-0000-0000-00000000000a" && alltrue([for assignment in concat(values(azurerm_subscription_policy_assignment.guardrail), [azurerm_subscription_policy_assignment.own, azurerm_subscription_policy_assignment.keep, azurerm_subscription_policy_assignment.keep_inside]) : assignment.subscription_id == "/subscriptions/99999999-0000-0000-0000-00000000000a"])
    error_message = "Azure returns IDs in lower case, and another case would show as a change"
  }
}

run "access_upper_case" {
  state_key = "access_upper_case"

  variables {
    access = [
      { group_id = "AAAAAAAA-0000-0000-0000-000000000001", role = "reader" },
      { group_id = "aaaaaaaa-0000-0000-0000-000000000001", role = "reader" },
    ]
  }

  assert {
    condition     = keys(azurerm_role_assignment.access) == ["reader/aaaaaaaa-0000-0000-0000-000000000001"] && azurerm_role_assignment.access["reader/aaaaaaaa-0000-0000-0000-000000000001"].principal_id == "aaaaaaaa-0000-0000-0000-000000000001"
    error_message = "one group written in two ways gets one grant, with the ID in lower case"
  }
}

run "access" {

  assert {
    condition     = { for grant in azurerm_role_assignment.access : grant.principal_id => grant.role_definition_name } == { "aaaaaaaa-0000-0000-0000-000000000001" = "Security Reader", "aaaaaaaa-0000-0000-0000-000000000002" = "Cost Management Reader", "aaaaaaaa-0000-0000-0000-000000000003" = "Reader", "aaaaaaaa-0000-0000-0000-000000000004" = "Reader" }
    error_message = "each group must get the one role that belongs to its own"
  }

  assert {
    condition     = alltrue([for grant in azurerm_role_assignment.access : grant.scope == "/subscriptions/33333333-3333-3333-3333-333333333333" && grant.principal_type == "Group"])
    error_message = "every grant is on this subscription and to a group"
  }
}

run "audit" {

  assert {
    condition     = azurerm_monitor_diagnostic_setting.audit[0].name == "factory-audit" && azurerm_monitor_diagnostic_setting.audit[0].target_resource_id == "/subscriptions/33333333-3333-3333-3333-333333333333"
    error_message = "the setting is factory-audit, on this subscription"
  }

  assert {
    condition     = azurerm_monitor_diagnostic_setting.audit[0].storage_account_id == var.log_destination
    error_message = "the logs go to log_destination"
  }

  assert {
    condition     = toset(azurerm_monitor_diagnostic_setting.audit[0].enabled_log[*].category) == toset(["Administrative", "Security", "ServiceHealth", "Alert", "Recommendation", "Policy", "Autoscale", "ResourceHealth"])
    error_message = "every category of the activity log is sent"
  }

  assert {
    condition     = output.enforced_by.audit_logs == "cloud"
    error_message = "central logs are held by Azure"
  }
}

run "audit_moved" {

  variables {
    log_destination = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/audit/providers/Microsoft.Storage/storageAccounts/acmeauditlogs2"
  }

  assert {
    condition     = azurerm_monitor_diagnostic_setting.audit[0].storage_account_id == "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/audit/providers/Microsoft.Storage/storageAccounts/acmeauditlogs2"
    error_message = "a new destination must reach the setting that is there"
  }
}

run "audit_local" {

  variables {
    guardrails = {
      allowed_regions    = ["eastus"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "local"
      required_tags      = ["app"]
    }
    log_destination = null
  }

  assert {
    condition     = length(azurerm_monitor_diagnostic_setting.audit) == 0 && output.enforced_by.audit_logs == "pipeline"
    error_message = "with local nothing is set up, and nothing is claimed"
  }
}
