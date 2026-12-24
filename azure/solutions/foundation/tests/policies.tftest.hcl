# The company's own policies.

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

override_resource {
  target = azurerm_management_group.level2["workloads/prod"]
  values = { id = "/providers/Microsoft.Management/managementGroups/mock-workloads-prod" }
}

override_resource {
  target = azurerm_policy_definition.this["deny-location"]
  values = { id = "/providers/Microsoft.Management/managementGroups/mock-workloads-prod/providers/Microsoft.Authorization/policyDefinitions/deny-location" }
}

override_resource {
  target = azurerm_policy_definition.this["audit-only"]
  values = { id = "/providers/Microsoft.Management/managementGroups/mock-platform/providers/Microsoft.Authorization/policyDefinitions/audit-only" }
}

run "policies" {
  variables {
    policies = [
      { name = "deny-location", place = "workloads/prod", document = "{\"displayName\": \"Deny a location\", \"description\": \"Nothing <here> & there\", \"mode\": \"All\", \"policyType\": \"Custom\", \"version\": \"1.0.0\", \"versions\": [\"1.0.0\"], \"metadata\": {\"category\": \"General\"}, \"parameters\": {\"where\": {\"type\": \"String\", \"defaultValue\": \"westus\", \"allowedValues\": [\"westus\"], \"metadata\": {\"displayName\": \"Where\", \"portalReview\": true}}, \"effect\": {\"type\": \"String\", \"defaultValue\": \"Deny\"}}, \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"[parameters('where')]\"}, \"then\": {\"effect\": \"[parameters('Effect')]\"}}}" },
      { name = "audit-only", place = "platform", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"Audit\"}}}" },
    ]
  }

  assert {
    condition     = length(azurerm_policy_definition.this) == 2 && length(azurerm_management_group_policy_assignment.this) == 2
    error_message = "one definition and one assignment per policy"
  }

  assert {
    condition = (azurerm_policy_definition.this["deny-location"].management_group_id == "/providers/Microsoft.Management/managementGroups/mock-workloads-prod" &&
      azurerm_management_group_policy_assignment.this["deny-location"].management_group_id == "/providers/Microsoft.Management/managementGroups/mock-workloads-prod" &&
      azurerm_policy_definition.this["audit-only"].management_group_id == "/providers/Microsoft.Management/managementGroups/mock-platform" &&
    azurerm_management_group_policy_assignment.this["audit-only"].management_group_id == "/providers/Microsoft.Management/managementGroups/mock-platform")
    error_message = "each policy is defined and assigned at its place"
  }

  assert {
    condition     = azurerm_management_group_policy_assignment.this["deny-location"].policy_definition_id == "/providers/Microsoft.Management/managementGroups/mock-workloads-prod/providers/Microsoft.Authorization/policyDefinitions/deny-location" && azurerm_management_group_policy_assignment.this["audit-only"].policy_definition_id == "/providers/Microsoft.Management/managementGroups/mock-platform/providers/Microsoft.Authorization/policyDefinitions/audit-only"
    error_message = "each assignment assigns its own definition"
  }

  assert {
    condition     = jsondecode(azurerm_policy_definition.this["deny-location"].policy_rule) == jsondecode("{\"if\": {\"field\": \"location\", \"equals\": \"[parameters('where')]\"}, \"then\": {\"effect\": \"[parameters('Effect')]\"}}")
    error_message = "the rule is the document's"
  }

  assert {
    condition     = jsondecode(azurerm_policy_definition.this["deny-location"].parameters) == jsondecode("{\"where\": {\"type\": \"String\", \"defaultValue\": \"westus\", \"allowedValues\": [\"westus\"], \"metadata\": {\"displayName\": \"Where\", \"portalReview\": true}}, \"effect\": {\"type\": \"String\", \"defaultValue\": \"Deny\"}}")
    error_message = "the parameters are the document's"
  }

  assert {
    condition     = jsondecode(azurerm_policy_definition.this["deny-location"].metadata) == jsondecode("{\"category\": \"General\"}")
    error_message = "the metadata is the document's"
  }

  assert {
    condition     = azurerm_policy_definition.this["deny-location"].mode == "All" && azurerm_policy_definition.this["audit-only"].mode == "Indexed" && azurerm_policy_definition.this["deny-location"].policy_type == "Custom"
    error_message = "the mode is the document's, and the definition is the company's own"
  }

  assert {
    condition     = azurerm_policy_definition.this["deny-location"].display_name == "Deny a location" && azurerm_policy_definition.this["deny-location"].description == "Nothing <here> & there" && azurerm_management_group_policy_assignment.this["deny-location"].display_name == "Deny a location" && azurerm_management_group_policy_assignment.this["deny-location"].description == "Nothing <here> & there"
    error_message = "the display name and description are the document's"
  }

  assert {
    condition     = azurerm_policy_definition.this["audit-only"].display_name == "audit-only" && azurerm_management_group_policy_assignment.this["audit-only"].display_name == "audit-only"
    error_message = "without a displayName the policy's own name is shown"
  }

  assert {
    condition     = azurerm_policy_definition.this["deny-location"].name == "deny-location-e70745" && azurerm_management_group_policy_assignment.this["deny-location"].name == "deny-location-e70745" && azurerm_policy_definition.this["audit-only"].name == "audit-only-571038" && azurerm_management_group_policy_assignment.this["audit-only"].name == "audit-only-571038"
    error_message = "a name is the policy's and a hash of its place and parameters, cut to what Azure takes"
  }

  assert {
    condition     = alltrue([for assignment in azurerm_management_group_policy_assignment.this : assignment.enforce && length(assignment.identity) == 0 && assignment.parameters == null])
    error_message = "assignments enforce, with no identity and no parameter values"
  }
}

run "long_names" {
  command = plan

  variables {
    policies = [
      { name = "deny-public-network-access-on-every-storage-account", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}}" },
      { name = "deny-public-network-access-on-every-key-vault", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}}" },
      { name = "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxa", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}}" },
      { name = "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxb", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}}" },
    ]
  }

  assert {
    condition     = alltrue([for a in azurerm_management_group_policy_assignment.this : length(a.name) <= 24]) && length(distinct([for a in azurerm_management_group_policy_assignment.this : a.name])) == 4
    error_message = "assignment names are at most 24 characters and stay apart"
  }

  assert {
    condition     = alltrue([for d in azurerm_policy_definition.this : length(d.name) <= 64]) && length(distinct([for d in azurerm_policy_definition.this : d.name])) == 4
    error_message = "definition names are at most 64 characters and stay apart"
  }
}

# A change that Azure makes in place keeps the name.
run "edited_keeps_its_name" {
  command = plan

  variables {
    policies = [{ name = "p", place = "workloads/prod", document = "{\"mode\": \"All\", \"parameters\": {\"where\": {\"type\": \"String\", \"defaultValue\": \"a\"}, \"other\": {\"type\": \"String\", \"defaultValue\": \"a\"}}, \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"y\"}, \"then\": {\"effect\": \"audit\"}}, \"displayName\": \"Other\", \"metadata\": {\"category\": \"c\"}}" }]
  }

  assert {
    condition     = azurerm_policy_definition.this["p"].name == "p-1317b9" && azurerm_management_group_policy_assignment.this["p"].name == "p-1317b9"
    error_message = "got ${azurerm_policy_definition.this["p"].name}"
  }
}

# What replaces the definition, or Azure refuses to change, gives it a new name, so that the new
# one can be made before the old one goes.
run "another_place_another_name" {
  command = plan

  variables {
    policies = [{ name = "p", place = "platform", document = "{\"mode\": \"Indexed\", \"parameters\": {\"where\": {\"type\": \"String\", \"defaultValue\": \"a\"}, \"other\": {\"type\": \"String\", \"defaultValue\": \"a\"}}, \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"deny\"}}}" }]
  }

  assert {
    condition     = azurerm_policy_definition.this["p"].name == "p-874a20" && azurerm_management_group_policy_assignment.this["p"].name == "p-874a20"
    error_message = "got ${azurerm_policy_definition.this["p"].name}"
  }
}

run "parameter_removed_another_name" {
  command = plan

  variables {
    policies = [{ name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"parameters\": {\"where\": {\"type\": \"String\", \"defaultValue\": \"a\"}}, \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"deny\"}}}" }]
  }

  assert {
    condition     = azurerm_policy_definition.this["p"].name == "p-7da25d" && azurerm_management_group_policy_assignment.this["p"].name == "p-7da25d"
    error_message = "got ${azurerm_policy_definition.this["p"].name}"
  }
}

run "parameter_renamed_another_name" {
  command = plan

  variables {
    policies = [{ name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"parameters\": {\"where\": {\"type\": \"String\", \"defaultValue\": \"a\"}, \"else\": {\"type\": \"String\", \"defaultValue\": \"a\"}}, \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"deny\"}}}" }]
  }

  assert {
    condition     = azurerm_policy_definition.this["p"].name == "p-8b1e12" && azurerm_management_group_policy_assignment.this["p"].name == "p-8b1e12"
    error_message = "got ${azurerm_policy_definition.this["p"].name}"
  }
}

run "parameter_retyped_another_name" {
  command = plan

  variables {
    policies = [{ name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"parameters\": {\"where\": {\"type\": \"String\", \"defaultValue\": \"a\"}, \"other\": {\"type\": \"Integer\", \"defaultValue\": 1}}, \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"deny\"}}}" }]
  }

  assert {
    condition     = azurerm_policy_definition.this["p"].name == "p-c08c8e" && azurerm_management_group_policy_assignment.this["p"].name == "p-c08c8e"
    error_message = "got ${azurerm_policy_definition.this["p"].name}"
  }
}

# Effects that act without an identity, in any spelling of their case.
run "accepted_effects" {
  command = plan

  variables {
    policies = [
      { name = "effect-0", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"audit\"}}}" },
      { name = "effect-1", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"Deny\"}}}" },
      { name = "effect-2", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"disabled\"}}}" },
      { name = "effect-3", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"AuditIfNotExists\"}}}" },
      { name = "effect-4", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"append\"}}}" },
      { name = "effect-5", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"denyAction\"}}}" },
      { name = "effect-6", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"manual\"}}}" },
      { name = "effect-7", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"addToNetworkGroup\"}}}" },
    ]
  }

  assert {
    condition     = length(azurerm_management_group_policy_assignment.this) == 8
    error_message = "these effects need nothing on the assignment"
  }
}

run "missing_place" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/nonprod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "unlisted_place" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "bad_json" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{not json" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "not_an_object" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "[{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}}]" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "unknown_field" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}, \"id\": \"x\"}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "misspelt_field" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}, \"displayname\": \"x\"}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "whole_definition" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"name\": \"x\", \"properties\": {\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}}}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "field_twice" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"mode\":\"All\",\"mode\":\"Indexed\",\"policyRule\":{\"if\":{},\"then\":{\"effect\":\"deny\"}}}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "wrong_type" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}, \"description\": [\"x\"]}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "metadata_not_object" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}, \"metadata\": \"x\"}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "no_mode" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "no_rule" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\"}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "no_effect" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {}}}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "built_in_type" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}, \"policyType\": \"BuiltIn\"}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "parameter_without_default" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}, \"parameters\": {\"where\": {\"type\": \"String\"}}}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "parameter_field_unknown" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}, \"parameters\": {\"where\": {\"type\": \"String\", \"defaultValue\": \"a\", \"schema\": {}}}}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "deploy_if_not_exists" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"deployIfNotExists\"}}}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "modify" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"Modify\"}}}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "modify_by_parameter" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"[parameters('effect')]\"}}, \"parameters\": {\"effect\": {\"type\": \"String\", \"defaultValue\": \"Modify\", \"allowedValues\": [\"Modify\", \"Disabled\"]}}}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "effect_parameter_missing" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"[parameters('Effect')]\"}}}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "effect_expression" {
  command = plan

  variables {
    policies = [
      { name = "p", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"type\", \"equals\": \"x\"}, \"then\": {\"effect\": \"[if(equals(1, 1), 'modify', 'deny')]\"}}}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "shortened_name_taken" {
  command = plan

  variables {
    policies = [
      { name = "deny-public-network-access-on-every-storage-account", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}}" },
      { name = "deny-public-netwo", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"parameters\": {\"n27185252\": {\"type\": \"String\", \"defaultValue\": \"a\"}}, \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}}" },
    ]
  }

  expect_failures = [azurerm_policy_definition.this]
}

run "name_character" {
  command = plan

  variables {
    policies = [
      { name = "deny/all", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}}" },
    ]
  }

  expect_failures = [var.policies]
}

run "name_ends_in_a_dot" {
  command = plan

  variables {
    policies = [
      { name = "deny.", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}}" },
    ]
  }

  expect_failures = [var.policies]
}

run "name_twice" {
  command = plan

  variables {
    policies = [
      { name = "Deny", place = "workloads/prod", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}}" },
      { name = "deny", place = "platform", document = "{\"mode\": \"Indexed\", \"policyRule\": {\"if\": {\"field\": \"location\", \"equals\": \"westus\"}, \"then\": {\"effect\": \"deny\"}}}" },
    ]
  }

  expect_failures = [var.policies]
}
