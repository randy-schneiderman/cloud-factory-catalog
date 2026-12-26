mock_provider "google" {
  source = "../../mocks"
}

# Not the values in the mocks, which every service account and pool has: a grant to another one must
# not pass.
override_resource {
  target = google_service_account.deploy
  values = {
    email = "factory-deploy@acme-orders-dev.iam.gserviceaccount.com"
    name  = "projects/acme-orders-dev/serviceAccounts/factory-deploy@acme-orders-dev.iam.gserviceaccount.com"
  }
}

override_resource {
  target = google_iam_workload_identity_pool.github
  values = { name = "projects/987654321098/locations/global/workloadIdentityPools/github" }
}

override_resource {
  target = google_iam_workload_identity_pool_provider.github
  values = { name = "projects/987654321098/locations/global/workloadIdentityPools/github/providers/github" }
}

override_resource {
  target = google_project_iam_custom_role.endpoint_user
  values = { name = "projects/acme-orders-dev/roles/factoryEndpointUser" }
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
    audit_logs         = "central"
    required_tags      = ["app", "owner", "environment", "cost_center"]
  }
  log_destination = "storage.googleapis.com/acme-audit-logs"
  tags            = { app = "orders", owner = "team-orders", environment = "dev", cost_center = "cc-1" }
  network = {
    id = "projects/acme-network/global/networks/shared-dev"
    subnets = [
      "projects/acme-network/regions/us-east1/subnetworks/apps",
      "projects/acme-network/regions/europe-west3/subnetworks/data",
    ]
  }
  state_bucket = "acme-orders-dev-tfstate"
}

run "handed_on" {
  assert {
    condition     = output.state != null && output.deploy_identity != null
    error_message = "with everything made the boundary is handed on"
  }
}

run "apis" {
  assert {
    condition = toset([for api in google_project_service.this : api.service]) == toset([
      "cloudresourcemanager.googleapis.com", "iam.googleapis.com", "iamcredentials.googleapis.com",
      "storage.googleapis.com", "sts.googleapis.com",
    ])
    error_message = "exactly the APIs used here must be enabled"
  }

  assert {
    condition     = alltrue([for api in google_project_service.this : api.project == "acme-orders-dev" && api.disable_on_destroy == false])
    error_message = "the APIs must be enabled in the boundary's project and stay on when the module goes"
  }
}

run "state" {
  assert {
    condition = (google_storage_bucket.state.name == "acme-orders-dev-tfstate" &&
      google_storage_bucket.state.project == "acme-orders-dev" &&
    google_storage_bucket.state.location == "us-east1")
    error_message = "the bucket must be named exactly state_bucket, in the boundary's project and region"
  }

  assert {
    condition = (google_storage_bucket.state.uniform_bucket_level_access == true &&
      google_storage_bucket.state.public_access_prevention == "enforced" &&
    google_storage_bucket.state.force_destroy == false)
    error_message = "the bucket must be private, and never emptied by a destroy"
  }

  assert {
    condition = (google_storage_bucket.state.versioning[0].enabled == true &&
    google_storage_bucket.state.soft_delete_policy[0].retention_duration_seconds == 2592000)
    error_message = "state must stay recoverable for 30 days"
  }

  assert {
    condition     = length(google_storage_bucket.state.lifecycle_rule) == 0
    error_message = "no rule may delete state"
  }

  # A hold or a retention time would stop Terraform from replacing state and removing its lock.
  assert {
    condition = (google_storage_bucket.state.default_event_based_hold != true &&
      google_storage_bucket.state.enable_object_retention != true &&
    length(google_storage_bucket.state.retention_policy) == 0)
    error_message = "state objects must stay replaceable"
  }

  assert {
    condition = (google_storage_bucket.state.requester_pays != true &&
      length(google_storage_bucket.state.website) == 0 &&
      length(google_storage_bucket.state.cors) == 0 &&
    length(google_storage_bucket.state.ip_filter) == 0)
    error_message = "the bucket must work for the pipeline, and serve no web page"
  }

  assert {
    condition = (google_storage_bucket_iam_member.state.bucket == "acme-orders-dev-tfstate" &&
      google_storage_bucket_iam_member.state.role == "roles/storage.objectUser" &&
      google_storage_bucket_iam_member.state.member == "serviceAccount:factory-deploy@acme-orders-dev.iam.gserviceaccount.com" &&
    length(google_storage_bucket_iam_member.state.condition) == 0)
    error_message = "the deploy identity may use the state objects, and nothing else in the bucket"
  }

  assert {
    condition     = output.state == { bucket = "acme-orders-dev-tfstate", prefix = "apps/" }
    error_message = "state must hold bucket and prefix only"
  }
}

run "trust" {
  assert {
    condition = (google_service_account.deploy.account_id == "factory-deploy" &&
      google_service_account.deploy.project == "acme-orders-dev" &&
    google_service_account.deploy.create_ignore_already_exists == null)
    error_message = "the deploy identity must be made here, never taken over"
  }

  assert {
    condition = (google_iam_workload_identity_pool.github.workload_identity_pool_id == "github" &&
      google_iam_workload_identity_pool.github.project == "acme-orders-dev" &&
      google_iam_workload_identity_pool_provider.github.workload_identity_pool_id == "github" &&
      google_iam_workload_identity_pool_provider.github.workload_identity_pool_provider_id == "github" &&
    google_iam_workload_identity_pool_provider.github.project == "acme-orders-dev")
    error_message = "the pool and its provider are both called github, in the boundary's project"
  }

  assert {
    condition = (google_iam_workload_identity_pool_provider.github.oidc[0].issuer_uri == "https://token.actions.githubusercontent.com" &&
      google_iam_workload_identity_pool_provider.github.oidc[0].allowed_audiences == null &&
    google_iam_workload_identity_pool_provider.github.oidc[0].jwks_json == null)
    error_message = "only GitHub's tokens, made for this provider"
  }

  assert {
    condition = (google_service_account.deploy.disabled != true &&
      google_iam_workload_identity_pool.github.disabled != true &&
    google_iam_workload_identity_pool_provider.github.disabled != true)
    error_message = "the account, the pool and the provider must be on"
  }

  assert {
    condition = (google_iam_workload_identity_pool.github.mode != "TRUST_DOMAIN" &&
      length(google_iam_workload_identity_pool.github.inline_trust_config) == 0 &&
      length(google_iam_workload_identity_pool.github.attestation_rules) == 0 &&
      length(google_iam_workload_identity_pool_provider.github.aws) == 0 &&
      length(google_iam_workload_identity_pool_provider.github.saml) == 0 &&
    length(google_iam_workload_identity_pool_provider.github.x509) == 0)
    error_message = "nothing but GitHub's tokens may be trusted"
  }

  assert {
    condition     = google_iam_workload_identity_pool_provider.github.attribute_condition == "assertion.sub == \"repo:acme@1234567/orders@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted\""
    error_message = "the token's subject must equal deploy_subject"
  }

  assert {
    condition     = google_iam_workload_identity_pool_provider.github.attribute_mapping == tomap({ "google.subject" = "assertion.repository_id + \":\" + assertion.environment" })
    error_message = "the subject must be the repository's ID and the environment, and nothing else mapped"
  }

  assert {
    condition = (google_service_account_iam_member.trust.service_account_id == "projects/acme-orders-dev/serviceAccounts/factory-deploy@acme-orders-dev.iam.gserviceaccount.com" &&
      google_service_account_iam_member.trust.role == "roles/iam.workloadIdentityUser" &&
      google_service_account_iam_member.trust.member == "principal://iam.googleapis.com/projects/987654321098/locations/global/workloadIdentityPools/github/subject/7654321:dev" &&
    length(google_service_account_iam_member.trust.condition) == 0)
    error_message = "only this repository's environment may act as the deploy identity"
  }

  assert {
    condition = output.deploy_identity == {
      deploy_as = "factory-deploy@acme-orders-dev.iam.gserviceaccount.com"
      auth      = "oidc"
      provider  = "projects/987654321098/locations/global/workloadIdentityPools/github/providers/github"
    }
    error_message = "deploy_identity must hold the account, oidc and the provider's full name only"
  }
}

# The full list: a role added here must be looked at for what the deploy identity must not do.
run "roles" {
  assert {
    condition = toset([for grant in google_project_iam_member.deploy : grant.role]) == toset([
      "roles/artifactregistry.admin",
      "roles/backupdr.admin",
      "roles/bigquery.admin",
      "roles/cloudsql.admin",
      "roles/compute.instanceAdmin.v1",
      "roles/compute.loadBalancerAdmin",
      "roles/container.admin",
      "roles/iam.serviceAccountCreator",
      "roles/iam.serviceAccountDeleter",
      "roles/iam.serviceAccountUser",
      "roles/run.admin",
      "roles/serviceusage.serviceUsageAdmin",
    ])
    error_message = "exactly these roles without a condition: none that holds rights on log sinks, organization policies, custom roles, workload identity pools, deny policies or access to service accounts"
  }

  assert {
    condition     = alltrue([for grant in google_project_iam_member.deploy : length(grant.condition) == 0])
    error_message = "these roles hold without a condition"
  }

  assert {
    condition = alltrue([for grant in concat(values(google_project_iam_member.deploy), [google_project_iam_member.endpoints, google_project_iam_member.storage, google_project_iam_member.grants]) :
    grant.project == "acme-orders-dev" && grant.member == "serviceAccount:factory-deploy@acme-orders-dev.iam.gserviceaccount.com"])
    error_message = "every role is on the boundary's project, for the deploy identity"
  }

  assert {
    condition = (google_project_iam_member.storage.role == "roles/storage.admin" &&
      length(google_project_iam_member.storage.condition) == 1 &&
    google_project_iam_member.storage.condition[0].expression == "resource.name != \"projects/_/buckets/acme-orders-dev-tfstate\" && !resource.name.startsWith(\"projects/_/buckets/acme-orders-dev-tfstate/\")")
    error_message = "storage.admin must leave out the state bucket and all in it, and no other bucket"
  }
}

# roles/viewer on the project would otherwise read the state, which can hold secrets.
run "state_viewers_get_nothing" {
  assert {
    condition = toset([for grant in google_storage_bucket_iam_binding.state_no_legacy_readers : "${grant.bucket} ${grant.role} ${length(grant.members)} ${length(grant.condition)}"]) == toset([
      "acme-orders-dev-tfstate roles/storage.legacyBucketReader 0 0",
      "acme-orders-dev-tfstate roles/storage.legacyObjectReader 0 0",
    ])
    error_message = "both legacy reader roles of the state bucket must be left with nobody"
  }
}

run "grants" {
  assert {
    condition = (google_project_iam_member.grants.role == "roles/resourcemanager.projectIamAdmin" &&
      length(google_project_iam_member.grants.condition) == 1 &&
      google_project_iam_member.grants.condition[0].expression == join("", [
        "api.getAttribute(\"iam.googleapis.com/modifiedGrantsByRole\", []).hasOnly([",
        "\"roles/cloudsql.client\", \"roles/cloudsql.instanceUser\", \"projects/acme-orders-dev/roles/factoryModelUser\", ",
        "\"roles/bigquery.dataEditor\", \"roles/bigquery.jobUser\", ",
        "\"roles/logging.logWriter\", \"roles/monitoring.metricWriter\", ",
        "\"roles/container.defaultNodeServiceAccount\", \"roles/container.developer\"])",
    ]))
    error_message = "it may grant or remove these nine roles and no other"
  }
}

run "model_role" {
  assert {
    condition = (google_project_iam_custom_role.model_user.project == "acme-orders-dev" &&
      google_project_iam_custom_role.model_user.role_id == "factoryModelUser" &&
      google_project_iam_custom_role.model_user.permissions == toset(["aiplatform.endpoints.predict"]) &&
    google_project_iam_custom_role.model_user.stage != "DISABLED")
    error_message = "the role may call models, and nothing else"
  }
}

# The deploy identity's own. The run grants shows that it can't pass it on.
run "endpoint_role" {
  assert {
    condition = (google_project_iam_custom_role.endpoint_user.project == "acme-orders-dev" &&
      google_project_iam_custom_role.endpoint_user.role_id == "factoryEndpointUser" &&
      google_project_iam_custom_role.endpoint_user.permissions == toset([
        "servicedirectory.namespaces.create", "servicedirectory.namespaces.delete",
        "servicedirectory.services.create", "servicedirectory.services.delete",
      ]) &&
    google_project_iam_custom_role.endpoint_user.stage != "DISABLED")
    error_message = "the role may list endpoints in Service Directory and take them off again, and nothing else"
  }

  assert {
    condition = (google_project_iam_member.endpoints.role == "projects/acme-orders-dev/roles/factoryEndpointUser" &&
    length(google_project_iam_member.endpoints.condition) == 0)
    error_message = "the deploy identity must hold the role"
  }
}

run "deny" {
  assert {
    condition = (google_iam_deny_policy.deploy.parent == "cloudresourcemanager.googleapis.com%2Fprojects%2Facme-orders-dev" &&
    google_iam_deny_policy.deploy.name == "factory-deploy")
    error_message = "the deny policy must sit on the boundary's project"
  }

  assert {
    condition = toset(flatten([for rule in google_iam_deny_policy.deploy.rules : rule.deny_rule[0].denied_permissions])) == toset([
      "iam.googleapis.com/roles.delete",
      "iam.googleapis.com/roles.update",
      "iam.googleapis.com/serviceAccountKeys.create",
      "iam.googleapis.com/serviceAccounts.disable",
      "iam.googleapis.com/serviceAccounts.setIamPolicy",
      "iam.googleapis.com/serviceAccounts.update",
      "iam.googleapis.com/workloadIdentityPoolProviders.create",
      "iam.googleapis.com/workloadIdentityPoolProviders.delete",
      "iam.googleapis.com/workloadIdentityPoolProviders.update",
      "iam.googleapis.com/workloadIdentityPools.create",
      "iam.googleapis.com/workloadIdentityPools.delete",
      "iam.googleapis.com/workloadIdentityPools.update",
      "logging.googleapis.com/sinks.create",
      "logging.googleapis.com/sinks.delete",
      "logging.googleapis.com/sinks.update",
      "orgpolicy.googleapis.com/policies.create",
      "orgpolicy.googleapis.com/policies.delete",
      "orgpolicy.googleapis.com/policies.update",
      "orgpolicy.googleapis.com/policy.set",
      "serviceusage.googleapis.com/consumerpolicy.update",
      "serviceusage.googleapis.com/services.disable",
    ])
    error_message = "every permission on the list must be denied"
  }

  assert {
    condition = alltrue([for rule in google_iam_deny_policy.deploy.rules :
      rule.deny_rule[0].denied_principals == tolist(["principal://iam.googleapis.com/projects/-/serviceAccounts/factory-deploy@acme-orders-dev.iam.gserviceaccount.com"]) &&
      rule.deny_rule[0].exception_principals == null &&
      rule.deny_rule[0].exception_permissions == null &&
    length(rule.deny_rule[0].denial_condition) == 0])
    error_message = "each rule holds always, for the deploy identity and no one else"
  }
}

run "network" {
  assert {
    condition = toset([for grant in google_compute_subnetwork_iam_member.deploy : "${grant.project} ${grant.region} ${grant.subnetwork} ${grant.role} ${grant.member} ${length(grant.condition)}"]) == toset([
      "acme-network us-east1 apps roles/compute.networkUser serviceAccount:factory-deploy@acme-orders-dev.iam.gserviceaccount.com 0",
      "acme-network europe-west3 data roles/compute.networkUser serviceAccount:factory-deploy@acme-orders-dev.iam.gserviceaccount.com 0",
    ])
    error_message = "the deploy identity may use each subnet, and nothing else on the host project"
  }
}

run "no_network" {
  variables {
    network = null
  }

  assert {
    condition     = length(google_compute_subnetwork_iam_member.deploy) == 0
    error_message = "without a network nothing is granted on a host project"
  }
}

run "network_without_subnets" {
  variables {
    network = { id = "projects/acme-network/global/networks/shared-dev", subnets = [] }
  }

  assert {
    condition     = length(google_compute_subnetwork_iam_member.deploy) == 0
    error_message = "a network may come without subnets"
  }
}

# ABANDON would leave a grant or a trust behind when the module drops it.
run "deletion" {
  assert {
    condition = alltrue([for policy in [
      google_storage_bucket.state.deletion_policy, google_service_account.deploy.deletion_policy,
      google_iam_workload_identity_pool.github.deletion_policy, google_iam_workload_identity_pool_provider.github.deletion_policy,
      google_iam_deny_policy.deploy.deletion_policy, google_project_iam_custom_role.model_user.deletion_policy,
      google_project_iam_custom_role.endpoint_user.deletion_policy,
    ] : policy != "ABANDON"])
    error_message = "nothing may stay behind unmanaged"
  }
}

# account sets up the logging on gcp.
run "log" {
  variables {
    log_destination = "storage.googleapis.com/acme-other-logs"
  }

  assert {
    condition = !strcontains(jsonencode([
      google_storage_bucket.state, google_storage_bucket_iam_member.state, google_project_iam_member.deploy,
      google_project_iam_member.storage, google_project_iam_member.grants, google_iam_deny_policy.deploy,
      google_service_account.deploy, output.state, output.deploy_identity,
    ]), "acme-other-logs")
    error_message = "log_destination is accepted and nothing uses it"
  }
}

run "local_logs" {
  variables {
    log_destination = null
  }

  assert {
    condition     = output.state.bucket == "acme-orders-dev-tfstate"
    error_message = "log_destination may be null"
  }
}
