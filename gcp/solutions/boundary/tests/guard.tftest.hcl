# An apply that failed part way must not hand the boundary on. The missing ID stands for a resource
# that was not made. Each run has a state of its own, since an ID is only given at creation.

mock_provider "google" {
  source = "../../mocks"
}

variables {
  boundary = {
    id       = "acme-orders-dev"
    app      = "orders"
    env      = "dev"
    region   = "us-east1"
    place    = "workloads/nonprod"
    cloud_id = "acme-orders-dev"
  }
  deploy_subject = "repo:acme@1234567/orders@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted"
  guardrails = {
    allowed_regions    = ["us-east1"]
    public_ip          = "denied"
    public_storage     = "denied"
    identity_keys      = "denied"
    encryption_at_rest = "required"
    audit_logs         = "local"
    required_tags      = []
  }
  log_destination = null
  tags            = {}
  network = {
    id      = "projects/acme-network/global/networks/shared-dev"
    subnets = ["projects/acme-network/regions/us-east1/subnetworks/apps"]
  }
  state_bucket = "acme-orders-dev-tfstate"
}

run "complete" {
  state_key = "complete"

  assert {
    condition     = output.state != null && output.deploy_identity != null
    error_message = "with everything made the boundary is handed on"
  }
}

run "bucket_missing" {
  state_key = "bucket_missing"

  override_resource {
    target = google_storage_bucket.state
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "state_grant_missing" {
  state_key = "state_grant_missing"

  override_resource {
    target = google_storage_bucket_iam_member.state
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "bucket_readers_left" {
  state_key = "bucket_readers_left"

  override_resource {
    target = google_storage_bucket_iam_binding.state_no_legacy_readers["roles/storage.legacyBucketReader"]
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on while viewers may see into the state bucket"
  }
}

run "object_readers_left" {
  state_key = "object_readers_left"

  override_resource {
    target = google_storage_bucket_iam_binding.state_no_legacy_readers["roles/storage.legacyObjectReader"]
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on while viewers may read the state"
  }
}

run "trust_missing" {
  state_key = "trust_missing"

  override_resource {
    target = google_service_account_iam_member.trust
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "provider_missing" {
  state_key = "provider_missing"

  override_resource {
    target = google_iam_workload_identity_pool_provider.github
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "deny_policy_missing" {
  state_key = "deny_policy_missing"

  override_resource {
    target = google_iam_deny_policy.deploy
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "role_missing" {
  state_key = "role_missing"

  override_resource {
    target = google_project_iam_member.deploy["roles/run.admin"]
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "storage_role_missing" {
  state_key = "storage_role_missing"

  override_resource {
    target = google_project_iam_member.storage
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "grant_role_missing" {
  state_key = "grant_role_missing"

  override_resource {
    target = google_project_iam_member.grants
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "model_role_missing" {
  state_key = "model_role_missing"

  override_resource {
    target = google_project_iam_custom_role.model_user
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "endpoint_role_missing" {
  state_key = "endpoint_role_missing"

  override_resource {
    target = google_project_iam_custom_role.endpoint_user
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "endpoint_grant_missing" {
  state_key = "endpoint_grant_missing"

  override_resource {
    target = google_project_iam_member.endpoints
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

run "subnet_grant_missing" {
  state_key = "subnet_grant_missing"

  override_resource {
    target = google_compute_subnetwork_iam_member.deploy["projects/acme-network/regions/us-east1/subnetworks/apps"]
    values = { id = "" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}

# What was last applied in full differs from what the outputs would now claim.
run "earlier_settings_applied" {
  state_key = "earlier_settings_applied"

  override_resource {
    target = terraform_data.applied
    values = { output = "the hash of earlier settings" }
  }

  assert {
    condition     = output.state == null && output.deploy_identity == null
    error_message = "the boundary must not be handed on"
  }
}
