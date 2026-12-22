# What the module must refuse. Each run changes one thing of a set that is accepted.

mock_provider "google" {
  source = "../../mocks"
}

mock_provider "time" {}

variables {
  boundary = {
    id          = "acme-orders-dev"
    app         = "orders"
    env         = "dev"
    region      = "us-east1"
    place       = "workloads/nonprod"
    place_id    = "folders/345678901234"
    existing_id = null
    email       = null
  }
  access = []
  org    = { root_id = "organizations/123456789012", billing_id = "000000-000000-000000" }
  guardrails = {
    allowed_regions    = ["us-east1"]
    public_ip          = "denied"
    public_storage     = "denied"
    identity_keys      = "denied"
    encryption_at_rest = "required"
    audit_logs         = "central"
    required_tags      = []
  }
  log_destination = "storage.googleapis.com/acme-audit-logs"
  tags            = {}
  network         = null
}

run "accepted" {
  command = plan

  assert {
    condition     = length(google_org_policy_policy.guardrail) == 10
    error_message = "the set the other runs change must be accepted"
  }
}

run "id_too_long" {
  command = plan

  variables {
    boundary = { id = "acme-orders-development-environment", app = "orders", env = "dev", region = "us-east1", place = "workloads/nonprod", place_id = "folders/345678901234", existing_id = null, email = null }
  }

  expect_failures = [var.boundary]
}

run "id_upper_case" {
  command = plan

  variables {
    boundary = { id = "Acme-orders-dev", app = "orders", env = "dev", region = "us-east1", place = "workloads/nonprod", place_id = "folders/345678901234", existing_id = null, email = null }
  }

  expect_failures = [var.boundary]
}

run "place_is_not_a_folder" {
  command = plan

  variables {
    boundary = { id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east1", place = "workloads/nonprod", place_id = "organizations/123456789012", existing_id = null, email = null }
  }

  expect_failures = [var.boundary]
}

# A supplied subscription is for azure only.
run "supplied_project" {
  command = plan

  variables {
    boundary = { id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east1", place = "workloads/nonprod", place_id = "folders/345678901234", existing_id = "acme-old-project", email = null }
  }

  expect_failures = [var.boundary]
}

run "unknown_role" {
  command = plan

  variables {
    access = [{ group_id = "orders@acme.example", role = "owner" }]
  }

  expect_failures = [var.access]
}

run "group_id_is_a_member" {
  command = plan

  variables {
    access = [{ group_id = "user:someone@acme.example", role = "reader" }]
  }

  expect_failures = [var.access]
}

run "group_id_is_not_an_email" {
  command = plan

  variables {
    access = [{ group_id = "orders", role = "reader" }]
  }

  expect_failures = [var.access]
}

run "no_region" {
  command = plan

  variables {
    guardrails = { allowed_regions = [], public_ip = "denied", public_storage = "denied", identity_keys = "denied", encryption_at_rest = "required", audit_logs = "central", required_tags = [] }
  }

  expect_failures = [var.guardrails]
}

# in:us-locations is a valid group, and would allow every region in the US.
run "region_is_a_country" {
  command = plan

  variables {
    guardrails = { allowed_regions = ["us"], public_ip = "denied", public_storage = "denied", identity_keys = "denied", encryption_at_rest = "required", audit_logs = "central", required_tags = [] }
  }

  expect_failures = [var.guardrails]
}

run "region_is_a_zone" {
  command = plan

  variables {
    guardrails = { allowed_regions = ["us-east1-b"], public_ip = "denied", public_storage = "denied", identity_keys = "denied", encryption_at_rest = "required", audit_logs = "central", required_tags = [] }
  }

  expect_failures = [var.guardrails]
}

run "region_is_a_group" {
  command = plan

  variables {
    guardrails = { allowed_regions = ["in:us-east1-locations"], public_ip = "denied", public_storage = "denied", identity_keys = "denied", encryption_at_rest = "required", audit_logs = "central", required_tags = [] }
  }

  expect_failures = [var.guardrails]
}

# A misspelled value must not count as the exception.
run "public_ip_misspelled" {
  command = plan

  variables {
    guardrails = { allowed_regions = ["us-east1"], public_ip = "Denied", public_storage = "denied", identity_keys = "denied", encryption_at_rest = "required", audit_logs = "central", required_tags = [] }
  }

  expect_failures = [var.guardrails]
}

run "public_storage_misspelled" {
  command = plan

  variables {
    guardrails = { allowed_regions = ["us-east1"], public_ip = "denied", public_storage = "denied ", identity_keys = "denied", encryption_at_rest = "required", audit_logs = "central", required_tags = [] }
  }

  expect_failures = [var.guardrails]
}

run "identity_keys_misspelled" {
  command = plan

  variables {
    guardrails = { allowed_regions = ["us-east1"], public_ip = "denied", public_storage = "denied", identity_keys = "deny", encryption_at_rest = "required", audit_logs = "central", required_tags = [] }
  }

  expect_failures = [var.guardrails]
}

run "encryption_at_rest_misspelled" {
  command = plan

  variables {
    guardrails = { allowed_regions = ["us-east1"], public_ip = "denied", public_storage = "denied", identity_keys = "denied", encryption_at_rest = "yes", audit_logs = "central", required_tags = [] }
  }

  expect_failures = [var.guardrails]
}

run "audit_logs_misspelled" {
  command = plan

  variables {
    guardrails = { allowed_regions = ["us-east1"], public_ip = "denied", public_storage = "denied", identity_keys = "denied", encryption_at_rest = "required", audit_logs = "Central", required_tags = [] }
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

run "destination_is_not_a_bucket" {
  command = plan

  variables {
    log_destination = "bigquery.googleapis.com/projects/acme-logs/datasets/audit"
  }

  expect_failures = [var.log_destination]
}

run "destination_has_a_folder" {
  command = plan

  variables {
    log_destination = "storage.googleapis.com/acme-audit-logs/orders"
  }

  expect_failures = [var.log_destination]
}

run "network_without_subnets" {
  command = plan

  variables {
    network = { id = "projects/acme-network/global/networks/shared-dev", subnets = [] }
  }

  expect_failures = [var.network]
}

run "network_id_is_malformed" {
  command = plan

  variables {
    network = { id = "projects/acme-network/networks/shared-dev", subnets = ["projects/acme-network/regions/us-east1/subnetworks/apps"] }
  }

  expect_failures = [var.network]
}

run "subnet_is_a_name" {
  command = plan

  variables {
    network = { id = "projects/acme-network/global/networks/shared-dev", subnets = ["apps"] }
  }

  expect_failures = [var.network]
}

run "subnet_of_another_project" {
  command = plan

  variables {
    network = { id = "projects/acme-network/global/networks/shared-dev", subnets = ["projects/acme-other/regions/us-east1/subnetworks/apps"] }
  }

  expect_failures = [var.network]
}
