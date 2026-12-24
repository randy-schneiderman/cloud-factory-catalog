mock_provider "aws" {
  source = "../../mocks"
}

variables {
  company        = "acme"
  starting_point = "new"
  org            = { root_id = "r-ab12", billing_id = "111122223333" }
  hierarchy      = ["platform", "workloads/prod"]
  policies       = []
  tags           = { managed_by = "cloud-factory" }
}

# Every run only plans: an OU is never destroyed, so one run's state could not be changed into the
# next one's hierarchy. The mock gives every OU the same ID, so each gets its own here, known at
# plan: a wrong parent or place then shows.
run "new" {
  command = plan

  override_resource {
    target          = aws_organizations_organizational_unit.level1["platform"]
    override_during = plan
    values          = { id = "ou-ab12-platform" }
  }
  override_resource {
    target          = aws_organizations_organizational_unit.level1["workloads"]
    override_during = plan
    values          = { id = "ou-ab12-workload" }
  }
  override_resource {
    target          = aws_organizations_organizational_unit.level2["workloads/prod"]
    override_during = plan
    values          = { id = "ou-ab12-prodprod" }
  }

  assert {
    condition = (
      toset(keys(aws_organizations_organizational_unit.level1)) == toset(["platform", "workloads"]) &&
      keys(aws_organizations_organizational_unit.level2) == ["workloads/prod"] &&
      length(aws_organizations_organizational_unit.level3) == 0 &&
      length(aws_organizations_organizational_unit.level4) == 0 &&
      length(aws_organizations_organizational_unit.level5) == 0
    )
    error_message = "there must be exactly the OUs platform, workloads and workloads/prod"
  }

  assert {
    condition = (
      aws_organizations_organizational_unit.level1["platform"].name == "platform" &&
      aws_organizations_organizational_unit.level1["workloads"].name == "workloads" &&
      aws_organizations_organizational_unit.level2["workloads/prod"].name == "prod"
    )
    error_message = "an OU is named by the last part of its path"
  }

  assert {
    condition = (
      aws_organizations_organizational_unit.level1["platform"].parent_id == "r-ab12" &&
      aws_organizations_organizational_unit.level1["workloads"].parent_id == "r-ab12" &&
      aws_organizations_organizational_unit.level2["workloads/prod"].parent_id == "ou-ab12-workload"
    )
    error_message = "the first level sits under the root, and prod under workloads"
  }

  assert {
    condition     = output.place_ids == tomap({ "platform" = "ou-ab12-platform", "workloads/prod" = "ou-ab12-prodprod" })
    error_message = "place_ids must hold exactly the paths of hierarchy, each with its own OU"
  }

  assert {
    condition     = length(aws_organizations_policy.this) == 0 && length(aws_organizations_policy_attachment.this) == 0
    error_message = "foundation adds no policy of its own"
  }
}

# Five levels, each under the one before. The same name under two parents is two OUs.
run "deep" {
  command = plan

  variables {
    hierarchy = ["a/b/c/d/e", "f/b", "a"]
  }

  override_resource {
    target          = aws_organizations_organizational_unit.level1["a"]
    override_during = plan
    values          = { id = "ou-ab12-aaaaaaaa" }
  }
  override_resource {
    target          = aws_organizations_organizational_unit.level1["f"]
    override_during = plan
    values          = { id = "ou-ab12-ffffffff" }
  }
  override_resource {
    target          = aws_organizations_organizational_unit.level2["a/b"]
    override_during = plan
    values          = { id = "ou-ab12-aaaabbbb" }
  }
  override_resource {
    target          = aws_organizations_organizational_unit.level2["f/b"]
    override_during = plan
    values          = { id = "ou-ab12-ffffbbbb" }
  }
  override_resource {
    target          = aws_organizations_organizational_unit.level3["a/b/c"]
    override_during = plan
    values          = { id = "ou-ab12-aabbcccc" }
  }
  override_resource {
    target          = aws_organizations_organizational_unit.level4["a/b/c/d"]
    override_during = plan
    values          = { id = "ou-ab12-abcddddd" }
  }
  override_resource {
    target          = aws_organizations_organizational_unit.level5["a/b/c/d/e"]
    override_during = plan
    values          = { id = "ou-ab12-abcdeeee" }
  }

  assert {
    condition = (
      aws_organizations_organizational_unit.level2["a/b"].parent_id == "ou-ab12-aaaaaaaa" &&
      aws_organizations_organizational_unit.level2["f/b"].parent_id == "ou-ab12-ffffffff" &&
      aws_organizations_organizational_unit.level3["a/b/c"].parent_id == "ou-ab12-aaaabbbb" &&
      aws_organizations_organizational_unit.level4["a/b/c/d"].parent_id == "ou-ab12-aabbcccc" &&
      aws_organizations_organizational_unit.level5["a/b/c/d/e"].parent_id == "ou-ab12-abcddddd" &&
      aws_organizations_organizational_unit.level5["a/b/c/d/e"].name == "e" &&
      aws_organizations_organizational_unit.level2["f/b"].name == "b"
    )
    error_message = "each OU must sit under the OU of its parent path"
  }

  assert {
    condition     = output.place_ids == tomap({ "a" = "ou-ab12-aaaaaaaa", "a/b/c/d/e" = "ou-ab12-abcdeeee", "f/b" = "ou-ab12-ffffbbbb" })
    error_message = "place_ids holds the listed paths only, not the parents made for them"
  }
}

run "existing" {
  command = plan

  variables {
    starting_point = "existing"
    org            = { root_id = "r-ab12", billing_id = "111122223333", parent_id = "ou-ab12-11111111" }
    hierarchy      = ["platform", "workloads/prod/eu/blue"]
  }

  override_resource {
    target          = aws_organizations_organizational_unit.level1["workloads"]
    override_during = plan
    values          = { id = "ou-ab12-workload" }
  }
  override_resource {
    target          = aws_organizations_organizational_unit.level2["workloads/prod"]
    override_during = plan
    values          = { id = "ou-ab12-prodprod" }
  }
  override_resource {
    target          = aws_organizations_organizational_unit.level3["workloads/prod/eu"]
    override_during = plan
    values          = { id = "ou-ab12-europeeu" }
  }

  assert {
    condition = alltrue([
      for unit in values(aws_organizations_organizational_unit.level1) : unit.parent_id == "ou-ab12-11111111"
    ]) && length(aws_organizations_organizational_unit.level1) == 2
    error_message = "the first level sits under org.parent_id"
  }

  assert {
    condition = alltrue([
      for unit in concat(
        values(aws_organizations_organizational_unit.level1),
        values(aws_organizations_organizational_unit.level2),
        values(aws_organizations_organizational_unit.level3),
        values(aws_organizations_organizational_unit.level4),
        values(aws_organizations_organizational_unit.level5),
      ) : unit.parent_id != "r-ab12"
    ])
    error_message = "with an existing organization, nothing may be created at the root"
  }
}

# A new organization may also name an OU to build under.
run "new_below_an_ou" {
  command = plan

  variables {
    org = { root_id = "r-ab12", billing_id = "111122223333", parent_id = "ou-ab12-11111111" }
  }

  assert {
    condition = alltrue([
      for unit in values(aws_organizations_organizational_unit.level1) : unit.parent_id == "ou-ab12-11111111"
    ]) && length(aws_organizations_organizational_unit.level1) == 2
    error_message = "the first level sits under org.parent_id when it is set"
  }
}

# The documents reach AWS as written: spacing, key order, policy variables and all.
run "policies" {
  command = plan

  variables {
    hierarchy = ["sec", "apps/live"]
    policies = [
      { name = "deny-root", place = "apps/live", document = "{\n  \"Version\": \"2012-10-17\",\n  \"Statement\": [{\"Effect\": \"Deny\", \"Action\": \"*\", \"Resource\": \"*\",\n    \"Condition\": {\"ArnLike\": {\"aws:PrincipalArn\": \"arn:aws:iam::$${aws:PrincipalAccount}:root\"}}}]\n}\n" },
      { name = "keep-logs", place = "sec", document = "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Sid\":\"%%{x}\",\"Effect\":\"Deny\",\"Action\":\"logs:DeleteLogGroup\",\"Resource\":\"*\"}]}" },
    ]
  }

  override_resource {
    target          = aws_organizations_organizational_unit.level1["sec"]
    override_during = plan
    values          = { id = "ou-ab12-platform" }
  }
  override_resource {
    target          = aws_organizations_organizational_unit.level2["apps/live"]
    override_during = plan
    values          = { id = "ou-ab12-prodprod" }
  }
  override_resource {
    target          = aws_organizations_policy.this["deny-root"]
    override_during = plan
    values          = { id = "p-denyroot" }
  }
  override_resource {
    target          = aws_organizations_policy.this["keep-logs"]
    override_during = plan
    values          = { id = "p-keeplogs" }
  }

  assert {
    condition     = toset(keys(aws_organizations_policy.this)) == toset(["deny-root", "keep-logs"])
    error_message = "one policy for each entry"
  }

  assert {
    condition = alltrue([
      for policy in var.policies :
      aws_organizations_policy.this[policy.name].content == policy.document &&
      aws_organizations_policy.this[policy.name].name == policy.name &&
      aws_organizations_policy.this[policy.name].type == "SERVICE_CONTROL_POLICY"
    ])
    error_message = "each policy is a service control policy with its own name and its document unchanged"
  }

  assert {
    condition = (
      aws_organizations_policy_attachment.this["deny-root"].target_id == "ou-ab12-prodprod" &&
      aws_organizations_policy_attachment.this["deny-root"].policy_id == "p-denyroot" &&
      aws_organizations_policy_attachment.this["keep-logs"].target_id == "ou-ab12-platform" &&
      aws_organizations_policy_attachment.this["keep-logs"].policy_id == "p-keeplogs" &&
      length(aws_organizations_policy_attachment.this) == 2
    )
    error_message = "each policy is attached to the OU of its own place"
  }
}

run "missing" {
  command = plan

  variables {
    policies = [{ name = "deny-root", place = "workloads/test", document = "{}" }]
  }

  expect_failures = [var.policies]
}

# A parent that is only implied by a path is not a place, as the factory's check has it.
run "implied_parent_is_not_a_place" {
  command = plan

  variables {
    policies = [{ name = "deny-root", place = "workloads", document = "{}" }]
  }

  expect_failures = [var.policies]
}

run "not_json" {
  command = plan

  variables {
    policies = [{ name = "deny-root", place = "platform", document = "Version: 2012-10-17" }]
  }

  expect_failures = [var.policies]
}

run "not_a_json_object" {
  command = plan

  variables {
    policies = [{ name = "deny-root", place = "platform", document = "[]" }]
  }

  expect_failures = [var.policies]
}

# {"a":"..."} is 8 characters around its text, so this one is 10240.
run "longest_document" {
  command = plan

  variables {
    policies = [{ name = "long", place = "platform", document = jsonencode({ a = format("%sxx", join("", [for i in range(1023) : "xxxxxxxxxx"])) }) }]
  }

  assert {
    condition     = length(aws_organizations_policy.this["long"].content) == 10240
    error_message = "a document of 10240 characters is allowed"
  }
}

run "document_too_long" {
  command = plan

  variables {
    policies = [{ name = "long", place = "platform", document = jsonencode({ a = format("%sxxx", join("", [for i in range(1023) : "xxxxxxxxxx"])) }) }]
  }

  expect_failures = [var.policies]
}

run "most_policies_per_place" {
  command = plan

  variables {
    policies = concat(
      [for i in range(9) : { name = "a${i}", place = "platform", document = "{}" }],
      [{ name = "other-place", place = "workloads/prod", document = "{}" }],
    )
  }

  assert {
    condition     = length(aws_organizations_policy_attachment.this) == 10
    error_message = "nine policies on a place are allowed"
  }
}

run "too_many_policies_per_place" {
  command = plan

  variables {
    policies = [for i in range(10) : { name = "a${i}", place = "platform", document = "{}" }]
  }

  expect_failures = [var.policies]
}

run "repeated_policy_name" {
  command = plan

  variables {
    policies = [
      { name = "same", place = "platform", document = "{}" },
      { name = "same", place = "workloads/prod", document = "{}" },
    ]
  }

  expect_failures = [var.policies]
}

run "too_deep" {
  command = plan

  variables {
    hierarchy = ["a/b/c/d/e/f"]
  }

  expect_failures = [var.hierarchy]
}

# org.parent_id already uses one of the five levels aws allows.
run "too_deep_below_a_parent" {
  command = plan

  variables {
    starting_point = "existing"
    org            = { root_id = "r-ab12", billing_id = "111122223333", parent_id = "ou-ab12-11111111" }
    hierarchy      = ["a/b/c/d/e"]
  }

  expect_failures = [var.hierarchy]
}

run "too_deep_below_a_parent_of_a_new_organization" {
  command = plan

  variables {
    org       = { root_id = "r-ab12", billing_id = "111122223333", parent_id = "ou-ab12-11111111" }
    hierarchy = ["a/b/c/d/e"]
  }

  expect_failures = [var.hierarchy]
}

# Never fall back to the root of an organization that is already in use.
run "existing_needs_a_parent" {
  command = plan

  variables {
    starting_point = "existing"
  }

  expect_failures = [var.org]
}

# The root, or anything but an OU, is not a branch to build under.
run "existing_parent_must_be_an_ou" {
  command = plan

  variables {
    starting_point = "existing"
    org            = { root_id = "r-ab12", billing_id = "111122223333", parent_id = "r-ab12" }
  }

  expect_failures = [var.org]
}

run "starting_point_is_known" {
  command = plan

  variables {
    starting_point = "Existing"
  }

  expect_failures = [var.starting_point]
}
