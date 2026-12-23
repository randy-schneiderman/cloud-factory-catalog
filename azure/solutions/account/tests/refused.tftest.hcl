# What the module must refuse. Each run changes one thing of a set that is accepted.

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

run "accepted" {
  command = plan

  assert {
    condition     = length(azurerm_subscription_policy_assignment.guardrail) == 17
    error_message = "the set the other runs change must be accepted"
  }
}

run "no_scope" {
  command = plan

  variables {
    org = {
      root_id    = "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000000"
      billing_id = "/providers/Microsoft.Billing/billingAccounts/1234567"
    }
  }

  expect_failures = [var.org]
}

run "scope_without_section" {
  command = plan

  variables {
    org = {
      root_id    = "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000000"
      billing_id = "/providers/Microsoft.Billing/billingAccounts/a1b2/billingProfiles/AAAA-BBBB"
    }
  }

  expect_failures = [var.org]
}

run "scope_with_more" {
  command = plan

  variables {
    org = {
      root_id    = "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000000"
      billing_id = "/providers/Microsoft.Billing/billingAccounts/1234567/enrollmentAccounts/7654321/x"
    }
  }

  expect_failures = [var.org]
}

run "id_upper_case" {
  command = plan

  variables {
    boundary = {
      id          = "Acme-orders-dev"
      app         = "orders"
      env         = "dev"
      region      = "eastus"
      place       = "workloads/nonprod"
      place_id    = "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
      existing_id = null
      email       = null
    }
  }

  expect_failures = [var.boundary]
}

run "id_too_long" {
  command = plan

  variables {
    boundary = {
      id          = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      app         = "orders"
      env         = "dev"
      region      = "eastus"
      place       = "workloads/nonprod"
      place_id    = "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
      existing_id = null
      email       = null
    }
  }

  expect_failures = [var.boundary]
}

run "id_ends_in_hyphen" {
  command = plan

  variables {
    boundary = {
      id          = "acme-orders-"
      app         = "orders"
      env         = "dev"
      region      = "eastus"
      place       = "workloads/nonprod"
      place_id    = "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
      existing_id = null
      email       = null
    }
  }

  expect_failures = [var.boundary]
}

run "place_is_a_subscription" {
  command = plan

  variables {
    boundary = {
      id          = "acme-orders-dev"
      app         = "orders"
      env         = "dev"
      region      = "eastus"
      place       = "workloads/nonprod"
      place_id    = "/subscriptions/33333333-3333-3333-3333-333333333333"
      existing_id = null
      email       = null
    }
  }

  expect_failures = [var.boundary]
}

run "place_is_a_path" {
  command = plan

  variables {
    boundary = {
      id          = "acme-orders-dev"
      app         = "orders"
      env         = "dev"
      region      = "eastus"
      place       = "workloads/nonprod"
      place_id    = "workloads/nonprod"
      existing_id = null
      email       = null
    }
  }

  expect_failures = [var.boundary]
}

run "supplied_is_not_an_id" {
  command = plan

  variables {
    boundary = {
      id          = "acme-orders-dev"
      app         = "orders"
      env         = "dev"
      region      = "eastus"
      place       = "workloads/nonprod"
      place_id    = "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
      existing_id = "acme-old-subscription"
      email       = null
    }
  }

  expect_failures = [var.boundary]
}

run "supplied_is_a_full_id" {
  command = plan

  variables {
    boundary = {
      id          = "acme-orders-dev"
      app         = "orders"
      env         = "dev"
      region      = "eastus"
      place       = "workloads/nonprod"
      place_id    = "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
      existing_id = "/subscriptions/33333333-3333-3333-3333-333333333333"
      email       = null
    }
  }

  expect_failures = [var.boundary]
}

run "supplied_is_empty" {
  command = plan

  variables {
    boundary = {
      id          = "acme-orders-dev"
      app         = "orders"
      env         = "dev"
      region      = "eastus"
      place       = "workloads/nonprod"
      place_id    = "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
      existing_id = ""
      email       = null
    }
  }

  expect_failures = [var.boundary]
}

run "unknown_role" {
  command = plan

  variables {
    access = [{ group_id = "aaaaaaaa-0000-0000-0000-000000000001", role = "owner" }]
  }

  expect_failures = [var.access]
}

run "group_is_an_email" {
  command = plan

  variables {
    access = [{ group_id = "orders@acme.example", role = "reader" }]
  }

  expect_failures = [var.access]
}

run "no_regions" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = []
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app"]
    }
  }

  expect_failures = [var.guardrails]
}

run "region_global" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["eastus", "global"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app"]
    }
  }

  expect_failures = [var.guardrails]
}

run "region_with_a_space" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["East US"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app"]
    }
  }

  expect_failures = [var.guardrails]
}

run "public_ip_misspelt" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["eastus"]
      public_ip          = "deny"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app"]
    }
  }

  expect_failures = [var.guardrails]
}

run "public_storage_misspelt" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["eastus"]
      public_ip          = "denied"
      public_storage     = "deny"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app"]
    }
  }

  expect_failures = [var.guardrails]
}

run "identity_keys_misspelt" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["eastus"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "deny"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app"]
    }
  }

  expect_failures = [var.guardrails]
}

run "encryption_misspelt" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["eastus"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "on"
      audit_logs         = "central"
      required_tags      = ["app"]
    }
  }

  expect_failures = [var.guardrails]
}

run "audit_misspelt" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["eastus"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "remote"
      required_tags      = ["app"]
    }
  }

  expect_failures = [var.guardrails]
}

run "tag_twice" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["eastus"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app", "App"]
    }
  }

  expect_failures = [var.guardrails]
}

run "tag_not_allowed" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["eastus"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["a/b"]
    }
  }

  expect_failures = [var.guardrails]
}

run "tag_empty" {
  command = plan

  variables {
    guardrails = {
      allowed_regions    = ["eastus"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = [""]
    }
  }

  expect_failures = [var.guardrails]
}

run "central_without_destination" {
  command = plan

  variables {
    log_destination = null
  }

  expect_failures = [var.log_destination]
}

run "destination_is_a_container" {
  command = plan

  variables {
    log_destination = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/audit/providers/Microsoft.Storage/storageAccounts/acmeauditlogs/blobServices/default/containers/logs"
  }

  expect_failures = [var.log_destination]
}

run "destination_is_a_workspace" {
  command = plan

  variables {
    log_destination = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/audit/providers/Microsoft.OperationalInsights/workspaces/acme"
  }

  expect_failures = [var.log_destination]
}
