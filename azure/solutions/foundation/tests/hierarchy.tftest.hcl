# The management groups. A file of its own for each tree: a later run that drops an earlier run's
# places is stopped by prevent_destroy.

mock_provider "azurerm" {
  source = "../../mocks"
}

variables {
  company        = "acme"
  starting_point = "new"
  org            = { root_id = "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000000", billing_id = "/providers/Microsoft.Billing/billingAccounts/1234567" }
  hierarchy      = ["platform", "workloads/prod"]
  policies       = []
  tags           = { managed_by = "cloud-factory" }
}

# The mocks give every management group the same ID.

override_resource {
  target = azurerm_management_group.level1["platform"]
  values = { id = "/providers/Microsoft.Management/managementGroups/mock-platform" }
}

override_resource {
  target = azurerm_management_group.level1["workloads"]
  values = { id = "/providers/Microsoft.Management/managementGroups/mock-workloads" }
}

override_resource {
  target = azurerm_management_group.level2["workloads/prod"]
  values = { id = "/providers/Microsoft.Management/managementGroups/mock-workloads-prod" }
}

run "new" {
  assert {
    condition     = toset(keys(azurerm_management_group.level1)) == toset(["platform", "workloads"]) && toset(keys(azurerm_management_group.level2)) == toset(["workloads/prod"])
    error_message = "three groups: the unlisted parent workloads is made too"
  }

  assert {
    condition     = azurerm_management_group.level1["platform"].name == "acme-platform" && azurerm_management_group.level1["workloads"].name == "acme-workloads" && azurerm_management_group.level2["workloads/prod"].name == "acme-workloads-prod"
    error_message = "a group is named after the company and its path"
  }

  assert {
    condition     = azurerm_management_group.level2["workloads/prod"].display_name == "prod"
    error_message = "a group is shown by the last part of its path"
  }

  assert {
    condition     = azurerm_management_group.level1["platform"].parent_management_group_id == "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000000" && azurerm_management_group.level1["workloads"].parent_management_group_id == "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000000"
    error_message = "the top groups sit under org.root_id"
  }

  assert {
    condition     = azurerm_management_group.level2["workloads/prod"].parent_management_group_id == "/providers/Microsoft.Management/managementGroups/mock-workloads"
    error_message = "prod sits under workloads"
  }

  assert {
    condition     = output.place_ids == tomap({ "platform" = "/providers/Microsoft.Management/managementGroups/mock-platform", "workloads/prod" = "/providers/Microsoft.Management/managementGroups/mock-workloads-prod" })
    error_message = "place_ids holds the full ID of each path in hierarchy, and nothing else"
  }
}
