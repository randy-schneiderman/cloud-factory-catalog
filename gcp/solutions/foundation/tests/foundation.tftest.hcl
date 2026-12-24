mock_provider "google" {
  source = "../../mocks"
}

variables {
  company        = "acme"
  starting_point = "new"
  org            = { root_id = "organizations/123456789012", billing_id = "000000-000000-000000" }
  hierarchy      = ["platform", "workloads", "workloads/prod"]
  policies       = []
  tags           = { managed_by = "cloud-factory" }
}

# The mocks give every folder the same ID.
override_resource {
  target = google_folder.level1["platform"]
  values = { name = "folders/100000000001" }
}

override_resource {
  target = google_folder.level1["workloads"]
  values = { name = "folders/100000000002" }
}

override_resource {
  target = google_folder.level2["workloads/prod"]
  values = { name = "folders/200000000001" }
}

run "new" {
  assert {
    condition     = length(google_folder.level1) == 2 && length(google_folder.level2) == 1 && length(concat(values(google_folder.level3), values(google_folder.level4), values(google_folder.level5))) == 0
    error_message = "there must be one folder for each place"
  }

  assert {
    condition     = google_folder.level1["platform"].parent == "organizations/123456789012" && google_folder.level1["workloads"].parent == "organizations/123456789012" && google_folder.level2["workloads/prod"].parent == "folders/100000000002"
    error_message = "top folders sit under org.root_id, and prod under workloads"
  }

  assert {
    condition     = google_folder.level1["platform"].display_name == "platform" && google_folder.level2["workloads/prod"].display_name == "prod"
    error_message = "a folder is named after the last part of its path"
  }

  assert {
    condition     = google_folder.level1["platform"].deletion_protection && google_folder.level1["workloads"].deletion_protection && google_folder.level2["workloads/prod"].deletion_protection
    error_message = "folders must be protected from deletion"
  }

  assert {
    condition     = output.place_ids == tomap({ platform = "folders/100000000001", workloads = "folders/100000000002", "workloads/prod" = "folders/200000000001" })
    error_message = "place_ids must map every path to its folder"
  }

  assert {
    condition     = length(google_org_policy_policy.this) == 0
    error_message = "without policies none is made: foundation applies no guardrails"
  }
}

run "existing" {
  variables {
    starting_point = "existing"
    org            = { root_id = "organizations/123456789012", billing_id = "000000-000000-000000", parent_id = "folders/210987654321" }
  }

  assert {
    condition     = google_folder.level1["platform"].parent == "folders/210987654321" && google_folder.level1["workloads"].parent == "folders/210987654321" && google_folder.level2["workloads/prod"].parent == "folders/100000000002"
    error_message = "top folders sit under org.parent_id, never under org.root_id"
  }
}

run "six_levels" {
  command = plan

  variables {
    hierarchy = ["a/b/c/d/e/f"]
  }

  expect_failures = [var.hierarchy]
}

run "long_name" {
  command = plan

  variables {
    hierarchy = ["workloads/abcdefghijklmnopqrstuvwxyz12345"]
  }

  expect_failures = [var.hierarchy]
}

run "name_ends_with_hyphen" {
  command = plan

  variables {
    hierarchy = ["workloads-"]
  }

  expect_failures = [var.hierarchy]
}

run "empty_part" {
  command = plan

  variables {
    hierarchy = ["workloads//prod"]
  }

  expect_failures = [var.hierarchy]
}

run "dot_in_name" {
  command = plan

  variables {
    hierarchy = ["work.loads"]
  }

  expect_failures = [var.hierarchy]
}

run "existing_without_parent" {
  command = plan

  variables {
    starting_point = "existing"
  }

  expect_failures = [var.org]
}

run "unknown_starting_point" {
  command = plan

  variables {
    starting_point = "greenfield"
  }

  expect_failures = [var.starting_point]
}

run "policies" {
  variables {
    policies = [
      { name = "allowed-locations", place = "workloads", document = "{\"name\": \"policies/gcp.resourceLocations\", \"spec\": {\"inheritFromParent\": false, \"rules\": [{\"values\": {\"allowedValues\": [\"in:us-locations\"], \"deniedValues\": [\"us-west1\"]}, \"condition\": {\"expression\": \"resource.matchTag('123456789012/env', 'prod')\", \"title\": \"prod\", \"description\": \"prod only\", \"location\": \"policy.json\"}}, {\"denyAll\": true}]}}" },
      { name = "no-serial-port", place = "workloads/prod", document = "{\"name\": \"policies/compute.disableSerialPortAccess\", \"spec\": {\"reset\": false, \"rules\": [{\"enforce\": false}]}, \"dryRunSpec\": {\"rules\": [{\"enforce\": true}]}}" },
      { name = "no-serial-port-platform", place = "platform", document = "{\"name\": \"policies/compute.disableSerialPortAccess\", \"spec\": {\"reset\": true}}" },
      { name = "trial", place = "platform", document = "{\"name\": \"policies/compute.managed.vmExternalIpAccess\", \"dryRunSpec\": {\"inheritFromParent\": true, \"rules\": [{\"allowAll\": true}, {\"enforce\": true, \"parameters\": {\"allowAll\": false, \"allowedLocations\": [\"us-east1\"]}}, {\"values\": {\"deniedValues\": [\"x\"]}, \"condition\": {\"expression\": \"e\"}}]}}" },
    ]
  }

  assert {
    condition     = length(google_org_policy_policy.this) == 4
    error_message = "there must be one policy for each entry"
  }

  assert {
    condition     = google_org_policy_policy.this["workloads/gcp.resourceLocations"].parent == "folders/100000000002" && google_org_policy_policy.this["workloads/gcp.resourceLocations"].name == "folders/100000000002/policies/gcp.resourceLocations" && google_org_policy_policy.this["workloads/prod/compute.disableSerialPortAccess"].parent == "folders/200000000001" && google_org_policy_policy.this["workloads/prod/compute.disableSerialPortAccess"].name == "folders/200000000001/policies/compute.disableSerialPortAccess" && google_org_policy_policy.this["platform/compute.disableSerialPortAccess"].parent == "folders/100000000001"
    error_message = "a policy sits on its place's folder"
  }

  assert {
    condition     = google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].inherit_from_parent == false && google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].reset == null && length(google_org_policy_policy.this["workloads/gcp.resourceLocations"].dry_run_spec) == 0 && length(google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].rules) == 2
    error_message = "inheritFromParent false must stay false, and both rules stay"
  }

  assert {
    condition     = google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].rules[0].values[0].allowed_values == tolist(["in:us-locations"]) && google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].rules[0].values[0].denied_values == tolist(["us-west1"]) && google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].rules[0].enforce == null && google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].rules[0].allow_all == null && google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].rules[0].deny_all == null && google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].rules[0].parameters == null
    error_message = "values must be passed on, and nothing added"
  }

  assert {
    condition     = google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].rules[0].condition[0].expression == "resource.matchTag('123456789012/env', 'prod')" && google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].rules[0].condition[0].title == "prod" && google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].rules[0].condition[0].description == "prod only" && google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].rules[0].condition[0].location == "policy.json"
    error_message = "the condition must be passed on"
  }

  assert {
    condition     = google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].rules[1].deny_all == "TRUE" && length(google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].rules[1].condition) == 0 && length(google_org_policy_policy.this["workloads/gcp.resourceLocations"].spec[0].rules[1].values) == 0
    error_message = "denyAll must be passed on"
  }

  assert {
    condition     = google_org_policy_policy.this["workloads/prod/compute.disableSerialPortAccess"].spec[0].rules[0].enforce == "FALSE" && google_org_policy_policy.this["workloads/prod/compute.disableSerialPortAccess"].spec[0].reset == false && google_org_policy_policy.this["workloads/prod/compute.disableSerialPortAccess"].spec[0].inherit_from_parent == null && google_org_policy_policy.this["workloads/prod/compute.disableSerialPortAccess"].dry_run_spec[0].rules[0].enforce == "TRUE"
    error_message = "enforce false must stay false, and the dry run must stay apart"
  }

  assert {
    condition     = google_org_policy_policy.this["platform/compute.disableSerialPortAccess"].spec[0].reset == true && length(google_org_policy_policy.this["platform/compute.disableSerialPortAccess"].spec[0].rules) == 0
    error_message = "reset must be passed on"
  }

  assert {
    condition     = length(google_org_policy_policy.this["platform/compute.managed.vmExternalIpAccess"].spec) == 0 && google_org_policy_policy.this["platform/compute.managed.vmExternalIpAccess"].dry_run_spec[0].inherit_from_parent == true && length(google_org_policy_policy.this["platform/compute.managed.vmExternalIpAccess"].dry_run_spec[0].rules) == 3 && google_org_policy_policy.this["platform/compute.managed.vmExternalIpAccess"].dry_run_spec[0].rules[0].allow_all == "TRUE"
    error_message = "a dry run alone must not be enforced"
  }

  assert {
    condition     = jsondecode(google_org_policy_policy.this["platform/compute.managed.vmExternalIpAccess"].dry_run_spec[0].rules[1].parameters) == jsondecode("{\"allowAll\":false,\"allowedLocations\":[\"us-east1\"]}") && google_org_policy_policy.this["platform/compute.managed.vmExternalIpAccess"].dry_run_spec[0].rules[2].values[0].denied_values == tolist(["x"]) && google_org_policy_policy.this["platform/compute.managed.vmExternalIpAccess"].dry_run_spec[0].rules[2].condition[0].expression == "e"
    error_message = "parameters, values and conditions of a dry run must be passed on"
  }
}

run "policy_on_unlisted_parent" {
  command = plan

  variables {
    hierarchy = ["platform", "workloads/prod"]
    policies = [
      { name = "early", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"enforce\": true}]}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "same_constraint_twice" {
  command = plan

  variables {
    policies = [
      { name = "one", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"enforce\": true}]}}" },
      { name = "two", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"enforce\": false}]}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "missing" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "sandbox", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"enforce\": true}]}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "not_json" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "name: policies/a.b" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "not_an_object" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "[\"policies/a.b\"]" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "no_name" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"spec\": {}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "name_without_policies" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"a.b\", \"spec\": {\"rules\": [{\"enforce\": true}]}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "name_with_parent" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"organizations/1/policies/a.b\", \"spec\": {\"rules\": [{\"enforce\": true}]}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "unknown_top_field" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"enforce\": true}]}, \"rules\": [{\"enforce\": true}]}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "snake_case" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"inherit_from_parent\": false}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "unknown_spec_field" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"etag\": \"x\"}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "unknown_rule_field" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"enforced\": true}]}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "unknown_values_field" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"values\": {\"allowed\": [\"a\"]}}]}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "unknown_condition_field" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"condition\": {\"expr\": \"x\"}}]}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "unknown_dry_run_field" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"dryRunSpec\": {\"rules\": [{\"enforced\": true}]}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "spec_is_a_list" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": []}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "rules_is_an_object" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": {\"enforce\": true}}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "rule_is_a_string" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [\"enforce\"]}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "enforce_is_a_string" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"enforce\": \"false\"}]}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "values_not_strings" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"values\": {\"allowedValues\": [1]}}]}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "condition_is_a_string" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"condition\": \"x\"}]}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "parameters_is_a_string" {
  command = plan

  variables {
    policies = [
      { name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"parameters\": \"{}\"}]}}" },
    ]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "one_rule_of_many_is_a_string" {
  command = plan

  variables {
    policies = [{ name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"values\": {\"allowedValues\": [\"a\"]}}, \"denyAll\"]}}" }]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "one_value_of_many_is_a_number" {
  command = plan

  variables {
    policies = [{ name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"values\": {\"deniedValues\": [\"a\", 2]}}]}}" }]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "flag_is_a_string" {
  command = plan

  variables {
    policies = [{ name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"inheritFromParent\": \"false\"}}" }]
  }

  expect_failures = [google_org_policy_policy.this]
}

# jsondecode keeps the last of two fields of one name, which would lose the first one's rules.
run "field_twice" {
  command = plan

  variables {
    policies = [{ name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"enforce\": true}], \"rules\": [{\"enforce\": false}]}}" }]
  }

  expect_failures = [google_org_policy_policy.this]
}

# Quotes and colons inside a text are not fields.
run "text_that_looks_like_fields" {
  command = plan

  variables {
    policies = [{ name = "fine", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"rules\": [{\"enforce\": true, \"condition\": {\"title\": \"a \\\"b\\\": \\\\\", \"description\" : \"x\\\":\"}}]}}" }]
  }

  assert {
    condition     = google_org_policy_policy.this["workloads/a.b"].spec[0].rules[0].condition[0].title == "a \"b\": \\"
    error_message = "a text with quotes must be passed on as it is"
  }
}

# Every field, on both sides, each with its own value. Google Cloud would not take such a rule; the
# module's job is to lose nothing of it.
run "every_field" {
  command = plan

  variables {
    policies = [{ name = "all", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": {\"inheritFromParent\": true, \"reset\": false, \"rules\": [{\"enforce\": true, \"allowAll\": false, \"denyAll\": true, \"values\": {\"allowedValues\": [\"a\"], \"deniedValues\": [\"b\"]}, \"condition\": {\"expression\": \"live expression\", \"title\": \"live title\", \"description\": \"live description\", \"location\": \"live location\"}, \"parameters\": {\"side\": 1}}]}, \"dryRunSpec\": {\"inheritFromParent\": false, \"reset\": true, \"rules\": [{\"enforce\": false, \"allowAll\": true, \"denyAll\": false, \"values\": {\"allowedValues\": [\"c\"], \"deniedValues\": [\"d\"]}, \"condition\": {\"expression\": \"trial expression\", \"title\": \"trial title\", \"description\": \"trial description\", \"location\": \"trial location\"}, \"parameters\": {\"side\": 2}}]}}" }]
  }

  assert {
    condition     = google_org_policy_policy.this["workloads/a.b"].spec[0].inherit_from_parent == true && google_org_policy_policy.this["workloads/a.b"].spec[0].reset == false && length(google_org_policy_policy.this["workloads/a.b"].spec[0].rules) == 1
    error_message = "spec: inheritFromParent and reset must be passed on"
  }

  assert {
    condition     = google_org_policy_policy.this["workloads/a.b"].spec[0].rules[0].enforce == "TRUE" && google_org_policy_policy.this["workloads/a.b"].spec[0].rules[0].allow_all == "FALSE" && google_org_policy_policy.this["workloads/a.b"].spec[0].rules[0].deny_all == "TRUE"
    error_message = "spec: enforce, allowAll and denyAll must be passed on"
  }

  assert {
    condition     = google_org_policy_policy.this["workloads/a.b"].spec[0].rules[0].values[0].allowed_values == tolist(["a"]) && google_org_policy_policy.this["workloads/a.b"].spec[0].rules[0].values[0].denied_values == tolist(["b"])
    error_message = "spec: the allowed and denied values must be passed on"
  }

  assert {
    condition     = google_org_policy_policy.this["workloads/a.b"].spec[0].rules[0].condition[0].expression == "live expression" && google_org_policy_policy.this["workloads/a.b"].spec[0].rules[0].condition[0].title == "live title" && google_org_policy_policy.this["workloads/a.b"].spec[0].rules[0].condition[0].description == "live description" && google_org_policy_policy.this["workloads/a.b"].spec[0].rules[0].condition[0].location == "live location"
    error_message = "spec: the whole condition must be passed on"
  }

  assert {
    condition     = jsondecode(google_org_policy_policy.this["workloads/a.b"].spec[0].rules[0].parameters).side == 1
    error_message = "spec: the parameters must be passed on"
  }

  assert {
    condition     = google_org_policy_policy.this["workloads/a.b"].dry_run_spec[0].inherit_from_parent == false && google_org_policy_policy.this["workloads/a.b"].dry_run_spec[0].reset == true && length(google_org_policy_policy.this["workloads/a.b"].dry_run_spec[0].rules) == 1
    error_message = "dry_run_spec: inheritFromParent and reset must be passed on"
  }

  assert {
    condition     = google_org_policy_policy.this["workloads/a.b"].dry_run_spec[0].rules[0].enforce == "FALSE" && google_org_policy_policy.this["workloads/a.b"].dry_run_spec[0].rules[0].allow_all == "TRUE" && google_org_policy_policy.this["workloads/a.b"].dry_run_spec[0].rules[0].deny_all == "FALSE"
    error_message = "dry_run_spec: enforce, allowAll and denyAll must be passed on"
  }

  assert {
    condition     = google_org_policy_policy.this["workloads/a.b"].dry_run_spec[0].rules[0].values[0].allowed_values == tolist(["c"]) && google_org_policy_policy.this["workloads/a.b"].dry_run_spec[0].rules[0].values[0].denied_values == tolist(["d"])
    error_message = "dry_run_spec: the allowed and denied values must be passed on"
  }

  assert {
    condition     = google_org_policy_policy.this["workloads/a.b"].dry_run_spec[0].rules[0].condition[0].expression == "trial expression" && google_org_policy_policy.this["workloads/a.b"].dry_run_spec[0].rules[0].condition[0].title == "trial title" && google_org_policy_policy.this["workloads/a.b"].dry_run_spec[0].rules[0].condition[0].description == "trial description" && google_org_policy_policy.this["workloads/a.b"].dry_run_spec[0].rules[0].condition[0].location == "trial location"
    error_message = "dry_run_spec: the whole condition must be passed on"
  }

  assert {
    condition     = jsondecode(google_org_policy_policy.this["workloads/a.b"].dry_run_spec[0].rules[0].parameters).side == 2
    error_message = "dry_run_spec: the parameters must be passed on"
  }
}

run "no_rules_at_all" {
  command = plan

  variables {
    policies = [{ name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\"}" }]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "both_specs_null" {
  command = plan

  variables {
    policies = [{ name = "broken", place = "workloads", document = "{\"name\": \"policies/a.b\", \"spec\": null, \"dryRunSpec\": null}" }]
  }

  expect_failures = [google_org_policy_policy.this]
}

run "existing_parent_not_a_folder" {
  command = plan

  variables {
    starting_point = "existing"
    org            = { root_id = "organizations/123456789012", billing_id = "000000-000000-000000", parent_id = "organizations/123456789012" }
  }

  expect_failures = [var.org]
}
