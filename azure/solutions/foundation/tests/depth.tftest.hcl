mock_provider "azurerm" {
  source = "../../mocks"
}

variables {
  company        = "acme"
  starting_point = "new"
  org            = { root_id = "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000000", billing_id = "/providers/Microsoft.Billing/billingAccounts/1234567" }
  hierarchy      = ["a/b/c/d/e"]
  policies       = []
  tags           = { managed_by = "cloud-factory" }
}

override_resource {
  target = azurerm_management_group.level1["a"]
  values = { id = "/providers/Microsoft.Management/managementGroups/mock-a" }
}

override_resource {
  target = azurerm_management_group.level2["a/b"]
  values = { id = "/providers/Microsoft.Management/managementGroups/mock-a-b" }
}

override_resource {
  target = azurerm_management_group.level3["a/b/c"]
  values = { id = "/providers/Microsoft.Management/managementGroups/mock-a-b-c" }
}

override_resource {
  target = azurerm_management_group.level4["a/b/c/d"]
  values = { id = "/providers/Microsoft.Management/managementGroups/mock-a-b-c-d" }
}

override_resource {
  target = azurerm_management_group.level5["a/b/c/d/e"]
  values = { id = "/providers/Microsoft.Management/managementGroups/mock-a-b-c-d-e" }
}

run "five_levels" {
  assert {
    condition = (azurerm_management_group.level3["a/b/c"].parent_management_group_id == "/providers/Microsoft.Management/managementGroups/mock-a-b" &&
      azurerm_management_group.level4["a/b/c/d"].parent_management_group_id == "/providers/Microsoft.Management/managementGroups/mock-a-b-c" &&
    azurerm_management_group.level5["a/b/c/d/e"].parent_management_group_id == "/providers/Microsoft.Management/managementGroups/mock-a-b-c-d")
    error_message = "each level sits under the one above"
  }

  assert {
    condition = (azurerm_management_group.level1["a"].display_name == "a" && azurerm_management_group.level2["a/b"].display_name == "b" &&
      azurerm_management_group.level3["a/b/c"].display_name == "c" && azurerm_management_group.level4["a/b/c/d"].display_name == "d" &&
    azurerm_management_group.level5["a/b/c/d/e"].display_name == "e")
    error_message = "every group is shown by the last part of its path"
  }

  assert {
    condition     = azurerm_management_group.level5["a/b/c/d/e"].name == "acme-a-b-c-d-e" && output.place_ids == tomap({ "a/b/c/d/e" = "/providers/Microsoft.Management/managementGroups/mock-a-b-c-d-e" })
    error_message = "the fifth level is a place like any other"
  }
}
