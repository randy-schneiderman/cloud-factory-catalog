# Inputs that are refused.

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

run "slash_and_hyphen" {
  command = plan

  variables {
    hierarchy = ["a/b", "a-b"]
  }

  expect_failures = [var.hierarchy]
}

run "unlisted_parent_and_hyphen" {
  command = plan

  variables {
    hierarchy = ["a/b/c", "a-b"]
  }

  expect_failures = [var.hierarchy]
}

run "six_levels" {
  command = plan

  variables {
    hierarchy = ["a/b/c/d/e/f"]
  }

  expect_failures = [var.hierarchy]
}

run "empty_part" {
  command = plan

  variables {
    hierarchy = ["a//b"]
  }

  expect_failures = [var.hierarchy]
}

run "upper_case" {
  command = plan

  variables {
    hierarchy = ["Platform"]
  }

  expect_failures = [var.hierarchy]
}

run "name_too_long" {
  command = plan

  variables {
    hierarchy = ["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"]
  }

  expect_failures = [var.hierarchy]
}

# 4 of "acme", a hyphen and 85 make the 90 that Azure allows.
run "name_just_fits" {
  command = plan

  variables {
    hierarchy = ["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"]
  }

  assert {
    condition     = length(azurerm_management_group.level1["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"].name) == 90
    error_message = "a name of 90 characters is allowed"
  }
}

run "bad_company" {
  command = plan

  variables {
    company = "a-c"
  }

  expect_failures = [var.company]
}

run "bad_starting_point" {
  command = plan

  variables {
    starting_point = "fresh"
  }

  expect_failures = [var.starting_point]
}

run "existing_without_parent" {
  command = plan

  variables {
    starting_point = "existing"
    org            = { root_id = "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000000", billing_id = "x" }
  }

  expect_failures = [var.org]
}

run "existing_parent_not_a_group" {
  command = plan

  variables {
    starting_point = "existing"
    org            = { root_id = "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000000", billing_id = "x", parent_id = "/subscriptions/33333333-3333-3333-3333-333333333333" }
  }

  expect_failures = [var.org]
}
