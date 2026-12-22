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

override_resource {
  target = azurerm_management_group.level1["platform"]
  values = { id = "/providers/Microsoft.Management/managementGroups/mock-platform" }
}

override_resource {
  target = azurerm_management_group.level1["workloads"]
  values = { id = "/providers/Microsoft.Management/managementGroups/mock-workloads" }
}

run "existing" {
  variables {
    starting_point = "existing"
    org = {
      root_id    = "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000000"
      billing_id = "/providers/Microsoft.Billing/billingAccounts/1234567"
      parent_id  = "/providers/Microsoft.Management/managementGroups/acme"
    }
  }

  assert {
    condition     = alltrue([for group in azurerm_management_group.level1 : group.parent_management_group_id == "/providers/Microsoft.Management/managementGroups/acme"])
    error_message = "with existing, the top groups sit under org.parent_id"
  }

  assert {
    condition     = !contains([for group in merge(azurerm_management_group.level1, azurerm_management_group.level2) : group.parent_management_group_id], "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000000")
    error_message = "with existing, nothing refers to org.root_id"
  }
}
