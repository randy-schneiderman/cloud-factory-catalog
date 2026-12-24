mock_provider "azurerm" {
  source = "../../mocks"
}

variables {
  context = {
    boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "33333333-3333-3333-3333-333333333333", app = "orders", env = "dev", region = "eastus" }
    naming   = { pattern = "acme-orders-dev-{resource}" }
    tags     = { app = "orders" }
  }
  resource_group = "acme-orders-dev-api"
  name           = "acme-orders-dev-api"
  grants = {
    documents = { scope = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/acme-orders-dev-api/providers/Microsoft.Storage/storageAccounts/acmeordersdevdocs", role = "Storage Blob Data Reader" }
    registry  = { scope = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/acme-orders-dev-api", role = "AcrPull" }
  }
}

run "identity" {
  assert {
    condition = (azurerm_user_assigned_identity.this.name == "acme-orders-dev-api"
      && azurerm_user_assigned_identity.this.resource_group_name == "acme-orders-dev-api"
      && azurerm_user_assigned_identity.this.location == "eastus"
    && azurerm_user_assigned_identity.this.tags == tomap({ app = "orders" }))
    error_message = "the identity must have the given name and group, in the boundary's region, with its tags"
  }

  assert {
    condition     = length(azurerm_role_assignment.this) == 2
    error_message = "there must be one role assignment per grant, and no other"
  }

  assert {
    condition = alltrue([for key, grant in var.grants :
      azurerm_role_assignment.this[key].scope == grant.scope
      && azurerm_role_assignment.this[key].role_definition_name == grant.role
      && azurerm_role_assignment.this[key].principal_id == azurerm_user_assigned_identity.this.principal_id
    && azurerm_role_assignment.this[key].principal_type == "ServicePrincipal"])
    error_message = "each grant gives its role at its scope to this identity only"
  }

  assert {
    condition = (output.id == azurerm_user_assigned_identity.this.id
      && output.client_id == azurerm_user_assigned_identity.this.client_id
    && output.principal_id == azurerm_user_assigned_identity.this.principal_id)
    error_message = "the outputs must be the identity's"
  }

  # A caller asserts on this that its identity has the roles it means to give, and no other.
  assert {
    condition     = jsonencode(output.grants) == jsonencode(var.grants)
    error_message = "the grants output must say each role given and where"
  }
}

run "no_grants" {
  variables {
    grants = {}
  }

  assert {
    condition     = length(azurerm_role_assignment.this) == 0
    error_message = "an identity with no grant gets no role"
  }

  assert {
    condition     = jsonencode(output.grants) == "{}"
    error_message = "the grants output must be empty without a grant"
  }
}

run "reserved_name" {
  command = plan

  variables {
    name = "factory-deploy-acme-orders-dev"
  }

  expect_failures = [azurerm_user_assigned_identity.this]
}

run "reserved_name_in_capitals" {
  command = plan

  variables {
    name = "Factory-api"
  }

  expect_failures = [azurerm_user_assigned_identity.this]
}

run "whole_subscription" {
  command = plan

  variables {
    grants = {
      wide = { scope = "/subscriptions/33333333-3333-3333-3333-333333333333", role = "Reader" }
    }
  }

  expect_failures = [var.grants]
}

run "subscription_in_other_case_with_slash" {
  command = plan

  variables {
    grants = {
      wide = { scope = "/Subscriptions/33333333-3333-3333-3333-333333333333/", role = "Reader" }
    }
  }

  expect_failures = [var.grants]
}

run "management_group" {
  command = plan

  variables {
    grants = {
      wide = { scope = "/providers/Microsoft.Management/managementGroups/acme", role = "Reader" }
    }
  }

  expect_failures = [var.grants]
}

run "management_group_in_other_case_with_slash" {
  command = plan

  variables {
    grants = {
      wide = { scope = "/PROVIDERS/microsoft.management/managementgroups/acme/", role = "Reader" }
    }
  }

  expect_failures = [var.grants]
}

run "tenant_root" {
  command = plan

  variables {
    grants = {
      wide = { scope = "/", role = "Reader" }
    }
  }

  expect_failures = [var.grants]
}
