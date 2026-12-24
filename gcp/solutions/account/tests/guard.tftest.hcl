# An apply that failed part way must not hand the project on. The missing ID stands for a resource
# that was not made. Each run has a state of its own, since an ID is only given at creation.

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

run "complete" {
  state_key = "complete"

  assert {
    condition     = output.cloud_id == "acme-orders-dev" && output.enforced_by != null
    error_message = "with everything made the project is handed on"
  }

  assert {
    condition     = terraform_data.applied.input == sha256(jsonencode({ policies = local.policies, default_grants = local.default_grants, audit_bucket = local.audit_bucket }))
    error_message = "the hash must cover every policy and the destination of the logs"
  }
}

run "default_grants_missing" {
  state_key = "default_grants_missing"

  override_resource {
    target = google_org_policy_policy.default_grants
    values = { id = "" }
  }

  assert {
    condition     = output.cloud_id == null && output.enforced_by == null
    error_message = "the project must not be handed on"
  }
}

run "guardrail_missing" {
  state_key = "guardrail_missing"

  override_resource {
    target = google_org_policy_policy.guardrail["gcp.resourceLocations"]
    values = { id = "" }
  }

  assert {
    condition     = output.cloud_id == null && output.enforced_by == null
    error_message = "the project must not be handed on"
  }
}

run "audit_writer_missing" {
  state_key = "audit_writer_missing"

  override_resource {
    target = google_storage_bucket_iam_member.audit_writer
    values = { id = "" }
  }

  assert {
    condition     = output.cloud_id == null && output.enforced_by == null
    error_message = "the project must not be handed on"
  }
}

run "default_accounts_kept" {
  state_key = "default_accounts_kept"

  override_resource {
    target = google_project_default_service_accounts.this
    values = { id = "" }
  }

  assert {
    condition     = output.cloud_id == null && output.enforced_by == null
    error_message = "the project must not be handed on"
  }
}

# What was last applied in full differs from what the outputs would now claim.
run "earlier_guardrails_applied" {
  state_key = "earlier_guardrails_applied"

  override_resource {
    target = terraform_data.applied
    values = { output = "the hash of earlier guardrails" }
  }

  assert {
    condition     = output.cloud_id == null && output.enforced_by == null
    error_message = "the project must not be handed on"
  }
}
