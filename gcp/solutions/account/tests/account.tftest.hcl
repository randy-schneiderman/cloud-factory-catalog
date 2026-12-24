mock_provider "google" {
  source = "../../mocks"
}

mock_provider "time" {}

# Not the number in the mocks, which every other project has: a grant to the service agents of
# another project, such as the Shared VPC host, must not pass.
override_resource {
  target = google_project.this
  values = { number = "987654321098" }
}

override_resource {
  target = google_project_iam_custom_role.billing_reader
  values = { name = "projects/acme-orders-dev/roles/factoryBillingReader" }
}

override_resource {
  target = google_logging_project_sink.audit
  values = { writer_identity = "serviceAccount:service-987654321098@gcp-sa-logging.iam.gserviceaccount.com" }
}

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
  access = [
    { group_id = "auditors@acme.example", role = "auditor" },
    { group_id = "finance@acme.example", role = "billing_reader" },
    { group_id = "orders@acme.example", role = "reader" },
    { group_id = "platform@acme.example", role = "reader" },
  ]
  org = { root_id = "organizations/123456789012", billing_id = "000000-000000-000000" }
  guardrails = {
    allowed_regions    = ["us-east1", "europe-west3"]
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
}

run "project" {
  assert {
    condition     = google_project.this.project_id == "acme-orders-dev" && google_project.this.name == "acme-orders-dev"
    error_message = "the project ID must be the boundary's ID, with nothing added"
  }

  assert {
    condition     = google_project.this.folder_id == "folders/345678901234" && google_project.this.org_id == null
    error_message = "the project must sit in the boundary's place"
  }

  assert {
    condition     = google_project.this.billing_account == "000000-000000-000000"
    error_message = "the project must be paid by org.billing_id"
  }

  assert {
    condition     = google_project.this.auto_create_network == false
    error_message = "the project must have no default network"
  }

  assert {
    condition     = google_project.this.deletion_policy == "PREVENT"
    error_message = "the project must be protected from being destroyed"
  }

  assert {
    condition     = output.cloud_id == "acme-orders-dev" && output.admin_role == null
    error_message = "cloud_id is the project ID, and gcp has no admin role"
  }
}

run "apis" {
  assert {
    condition = toset([for api in google_project_service.this : api.service]) == toset([
      "serviceusage.googleapis.com", "cloudresourcemanager.googleapis.com", "compute.googleapis.com",
      "container.googleapis.com", "run.googleapis.com",
    ])
    error_message = "exactly the five APIs of the contract must be enabled"
  }

  assert {
    condition     = alltrue([for api in google_project_service.this : api.project == "acme-orders-dev" && api.disable_on_destroy == false])
    error_message = "the APIs must be enabled in the new project and stay on when the module goes"
  }

  assert {
    condition     = time_sleep.service_agents.create_duration == "60s"
    error_message = "Google needs a minute to make the service agents"
  }
}

run "service_agent" {
  # The API's documented examples use the project's number.
  assert {
    condition     = google_workload_identity_service_agent.cloud_run.parent == "projects/987654321098/locations/global/serviceProducers/run.googleapis.com"
    error_message = "the Cloud Run service agent of this project must be made"
  }

  assert {
    condition = (google_project_iam_member.cloud_run_agent.project == "acme-orders-dev" &&
      google_project_iam_member.cloud_run_agent.role == "roles/run.serviceAgent" &&
    google_project_iam_member.cloud_run_agent.member == "serviceAccount:service-987654321098@serverless-robot-prod.iam.gserviceaccount.com")
    error_message = "the agent must have its own role on this project"
  }
}

run "default_service_accounts" {
  assert {
    condition = (google_project_default_service_accounts.this.project == "acme-orders-dev" &&
      google_project_default_service_accounts.this.action == "DEPRIVILEGE" &&
    google_project_default_service_accounts.this.restore_policy == "NONE")
    error_message = "the default service accounts must lose roles/editor for good"
  }
}

run "default_grants" {
  assert {
    condition = (google_org_policy_policy.default_grants.parent == "projects/acme-orders-dev" &&
      google_org_policy_policy.default_grants.name == "projects/acme-orders-dev/policies/iam.automaticIamGrantsForDefaultServiceAccounts" &&
      length(google_org_policy_policy.default_grants.spec) == 1 &&
      length(google_org_policy_policy.default_grants.dry_run_spec) == 0 &&
      google_org_policy_policy.default_grants.spec[0].reset != true &&
      length(google_org_policy_policy.default_grants.spec[0].rules) == 1 &&
      length(google_org_policy_policy.default_grants.spec[0].rules[0].condition) == 0 &&
    google_org_policy_policy.default_grants.spec[0].rules[0].enforce == "TRUE")
    error_message = "no default service account may get a role by itself in this project"
  }
}

run "policies" {
  assert {
    condition = toset(keys(google_org_policy_policy.guardrail)) == toset([
      "gcp.resourceLocations",
      "compute.vmExternalIpAccess",
      "sql.restrictPublicIp",
      "compute.restrictLoadBalancerCreationForTypes",
      "compute.restrictProtocolForwardingCreationForTypes",
      "run.allowedIngress",
      "storage.publicAccessPrevention",
      "iam.disableServiceAccountKeyCreation",
      "iam.disableServiceAccountKeyUpload",
      "storage.restrictAuthTypes",
    ])
    error_message = "every guardrail with a constraint must have its policy, and no other"
  }

  assert {
    condition = alltrue([for constraint, policy in google_org_policy_policy.guardrail :
    policy.parent == "projects/acme-orders-dev" && policy.name == "projects/acme-orders-dev/policies/${constraint}"])
    error_message = "each policy must be set on the project"
  }

  assert {
    condition = alltrue([for policy in google_org_policy_policy.guardrail :
      length(policy.spec) == 1 && length(policy.dry_run_spec) == 0 && length(policy.spec[0].rules) == 1 &&
    length(policy.spec[0].rules[0].condition) == 0 && policy.spec[0].reset != true])
    error_message = "each policy must be in force, with one rule and no condition"
  }

  # Merged with a folder's policy, a list of what is allowed would grow by what that one allows. A
  # list of what is denied only gets stricter.
  assert {
    condition = { for constraint, policy in google_org_policy_policy.guardrail : constraint => policy.spec[0].inherit_from_parent } == {
      "gcp.resourceLocations"                              = false
      "compute.vmExternalIpAccess"                         = false
      "sql.restrictPublicIp"                               = false
      "compute.restrictLoadBalancerCreationForTypes"       = true
      "compute.restrictProtocolForwardingCreationForTypes" = false
      "run.allowedIngress"                                 = false
      "storage.publicAccessPrevention"                     = false
      "iam.disableServiceAccountKeyCreation"               = false
      "iam.disableServiceAccountKeyUpload"                 = false
      "storage.restrictAuthTypes"                          = true
    }
    error_message = "only the two lists of what is denied are merged with the policy above"
  }

  assert {
    condition = (
      toset(google_org_policy_policy.guardrail["gcp.resourceLocations"].spec[0].rules[0].values[0].allowed_values) == toset(["in:us-east1-locations", "in:europe-west3-locations"]) &&
      google_org_policy_policy.guardrail["gcp.resourceLocations"].spec[0].rules[0].values[0].denied_values == null &&
      google_org_policy_policy.guardrail["gcp.resourceLocations"].spec[0].rules[0].allow_all == null &&
    google_org_policy_policy.guardrail["gcp.resourceLocations"].spec[0].rules[0].enforce == null)
    error_message = "only the allowed regions, each as a value group"
  }

  assert {
    condition = (
      google_org_policy_policy.guardrail["compute.vmExternalIpAccess"].spec[0].rules[0].deny_all == "TRUE" &&
      google_org_policy_policy.guardrail["compute.vmExternalIpAccess"].spec[0].rules[0].enforce == null &&
    length(google_org_policy_policy.guardrail["compute.vmExternalIpAccess"].spec[0].rules[0].values) == 0)
    error_message = "no VM may have an external address"
  }

  assert {
    condition = alltrue([for constraint in ["sql.restrictPublicIp", "storage.publicAccessPrevention", "iam.disableServiceAccountKeyCreation", "iam.disableServiceAccountKeyUpload"] :
      google_org_policy_policy.guardrail[constraint].spec[0].rules[0].enforce == "TRUE" &&
      google_org_policy_policy.guardrail[constraint].spec[0].rules[0].deny_all == null &&
    length(google_org_policy_policy.guardrail[constraint].spec[0].rules[0].values) == 0])
    error_message = "a yes-or-no constraint must be enforced"
  }

  assert {
    condition = jsonencode({ for constraint in ["compute.restrictLoadBalancerCreationForTypes", "compute.restrictProtocolForwardingCreationForTypes", "run.allowedIngress", "storage.restrictAuthTypes"] :
      constraint => [for rule in google_org_policy_policy.guardrail[constraint].spec[0].rules :
      [rule.values[0].allowed_values, rule.values[0].denied_values, rule.allow_all, rule.deny_all, rule.enforce]]
      }) == jsonencode({
      "compute.restrictLoadBalancerCreationForTypes"       = [[null, ["in:EXTERNAL"], null, null, null]]
      "compute.restrictProtocolForwardingCreationForTypes" = [[["INTERNAL"], null, null, null, null]]
      "run.allowedIngress"                                 = [[["internal"], null, null, null, null]]
      "storage.restrictAuthTypes"                          = [[null, ["in:ALL_HMAC_SIGNED_REQUESTS"], null, null, null]]
    })
    error_message = "no external load balancer or forwarding, only internal Cloud Run ingress, and no HMAC keys"
  }

  assert {
    condition = output.enforced_by == {
      allowed_regions    = "cloud"
      public_ip          = "cloud"
      public_storage     = "cloud"
      identity_keys      = "cloud"
      encryption_at_rest = "cloud"
      audit_logs         = "cloud"
      required_tags      = "pipeline"
    }
    error_message = "the cloud enforces all but the tags"
  }
}

# After the first list, in the same state.
run "other_regions" {
  variables {
    guardrails = {
      allowed_regions    = ["us-west1"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app"]
    }
  }

  assert {
    condition     = google_org_policy_policy.guardrail["gcp.resourceLocations"].spec[0].rules[0].values[0].allowed_values == tolist(["in:us-west1-locations"])
    error_message = "the new list must replace the old one"
  }
}

run "public_ip_exception" {
  variables {
    guardrails = {
      allowed_regions    = ["us-east1"]
      public_ip          = "allowed"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app"]
    }
  }

  assert {
    condition = toset(keys(google_org_policy_policy.guardrail)) == toset([
      "gcp.resourceLocations",
      "storage.publicAccessPrevention",
      "iam.disableServiceAccountKeyCreation",
      "iam.disableServiceAccountKeyUpload",
      "storage.restrictAuthTypes",
    ])
    error_message = "with public_ip allowed its five policies go, and only they"
  }

  assert {
    condition     = output.enforced_by.public_ip == "pipeline" && output.enforced_by.public_storage == "cloud" && output.enforced_by.identity_keys == "cloud"
    error_message = "nothing in the cloud enforces public_ip any more, and the others still hold"
  }
}

run "public_storage_exception" {
  variables {
    guardrails = {
      allowed_regions    = ["us-east1"]
      public_ip          = "denied"
      public_storage     = "allowed"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app"]
    }
  }

  assert {
    condition = toset(keys(google_org_policy_policy.guardrail)) == toset([
      "gcp.resourceLocations",
      "compute.vmExternalIpAccess",
      "sql.restrictPublicIp",
      "compute.restrictLoadBalancerCreationForTypes",
      "compute.restrictProtocolForwardingCreationForTypes",
      "run.allowedIngress",
      "iam.disableServiceAccountKeyCreation",
      "iam.disableServiceAccountKeyUpload",
      "storage.restrictAuthTypes",
    ])
    error_message = "with public_storage allowed its policy goes, and only it"
  }

  assert {
    condition     = output.enforced_by.public_storage == "pipeline" && output.enforced_by.public_ip == "cloud" && output.enforced_by.identity_keys == "cloud"
    error_message = "nothing in the cloud enforces public_storage any more, and the others still hold"
  }
}

run "identity_keys_exception" {
  variables {
    guardrails = {
      allowed_regions    = ["us-east1"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "allowed"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app"]
    }
  }

  assert {
    condition = toset(keys(google_org_policy_policy.guardrail)) == toset([
      "gcp.resourceLocations",
      "compute.vmExternalIpAccess",
      "sql.restrictPublicIp",
      "compute.restrictLoadBalancerCreationForTypes",
      "compute.restrictProtocolForwardingCreationForTypes",
      "run.allowedIngress",
      "storage.publicAccessPrevention",
    ])
    error_message = "with identity_keys allowed its three policies go, and only they"
  }

  assert {
    condition     = output.enforced_by.identity_keys == "pipeline" && output.enforced_by.public_ip == "cloud" && output.enforced_by.public_storage == "cloud"
    error_message = "nothing in the cloud enforces identity_keys any more, and the others still hold"
  }
}

run "encryption_exception" {
  variables {
    guardrails = {
      allowed_regions    = ["us-east1"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "optional"
      audit_logs         = "central"
      required_tags      = []
    }
  }

  assert {
    condition     = length(google_org_policy_policy.guardrail) == 10 && output.enforced_by.encryption_at_rest == "pipeline" && output.enforced_by.required_tags == "pipeline"
    error_message = "a value that restricts nothing is pipeline, as the contract says"
  }
}

run "access" {
  assert {
    condition = toset([for grant in google_project_iam_member.access : "${grant.project} ${grant.member} ${grant.role}"]) == toset([
      "acme-orders-dev group:auditors@acme.example roles/iam.securityReviewer",
      "acme-orders-dev group:finance@acme.example projects/acme-orders-dev/roles/factoryBillingReader",
      "acme-orders-dev group:orders@acme.example roles/viewer",
      "acme-orders-dev group:platform@acme.example roles/viewer",
    ])
    error_message = "each group must get its own read-only role on this project, and nothing else"
  }

  assert {
    condition = (google_project_iam_custom_role.billing_reader[0].project == "acme-orders-dev" &&
      google_project_iam_custom_role.billing_reader[0].role_id == "factoryBillingReader" &&
    google_project_iam_custom_role.billing_reader[0].permissions == toset(["billing.resourceCosts.get", "resourcemanager.projects.get"]))
    error_message = "the billing role may read costs and see the project, and nothing else"
  }
}

run "no_billing_reader" {
  variables {
    access = [{ group_id = "orders@acme.example", role = "reader" }]
  }

  assert {
    condition     = length(google_project_iam_custom_role.billing_reader) == 0 && length(google_project_iam_member.access) == 1
    error_message = "without a billing_reader there is no custom role"
  }
}

run "audit" {
  assert {
    condition = (google_logging_project_sink.audit[0].name == "factory-audit" &&
      google_logging_project_sink.audit[0].project == "acme-orders-dev" &&
      google_logging_project_sink.audit[0].destination == "storage.googleapis.com/acme-audit-logs" &&
      google_logging_project_sink.audit[0].unique_writer_identity &&
    google_logging_project_sink.audit[0].disabled != true)
    error_message = "the project's sink must send to log_destination, as a writer of its own"
  }

  assert {
    condition     = google_logging_project_sink.audit[0].filter == "logName:\"cloudaudit.googleapis.com\"" && length(google_logging_project_sink.audit[0].exclusions) == 0
    error_message = "every audit log goes to the sink, and other logs do not"
  }

  assert {
    condition = (google_storage_bucket_iam_member.audit_writer[0].bucket == "acme-audit-logs" &&
      google_storage_bucket_iam_member.audit_writer[0].role == "roles/storage.objectCreator" &&
    google_storage_bucket_iam_member.audit_writer[0].member == "serviceAccount:service-987654321098@gcp-sa-logging.iam.gserviceaccount.com")
    error_message = "the sink's writer may create objects in the destination, and nothing more"
  }
}

run "audit_local" {
  variables {
    guardrails = {
      allowed_regions    = ["us-east1"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "local"
      required_tags      = ["app"]
    }
    log_destination = null
  }

  assert {
    condition     = length(google_logging_project_sink.audit) == 0 && length(google_storage_bucket_iam_member.audit_writer) == 0
    error_message = "with local nothing is set up"
  }

  assert {
    condition     = output.enforced_by.audit_logs == "pipeline"
    error_message = "local restricts nothing"
  }
}

run "network" {
  assert {
    condition     = google_compute_shared_vpc_service_project.this[0].host_project == "acme-network" && google_compute_shared_vpc_service_project.this[0].service_project == "acme-orders-dev"
    error_message = "the project must be attached to the network's host project"
  }

  assert {
    condition = toset([for grant in google_compute_subnetwork_iam_member.service_agent :
      "${grant.project} ${grant.region} ${grant.subnetwork} ${grant.role} ${grant.member}"]) == toset(flatten([
        for subnet in ["us-east1 apps", "europe-west3 data"] : [
          for agent in [
            "987654321098@cloudservices.gserviceaccount.com",
            "service-987654321098@container-engine-robot.iam.gserviceaccount.com",
            "service-987654321098@serverless-robot-prod.iam.gserviceaccount.com",
    ] : "acme-network ${subnet} roles/compute.networkUser serviceAccount:${agent}"]]))
    error_message = "this project's three service agents, and no other, may use each subnet"
  }

  assert {
    condition = (google_project_iam_member.gke_host_agent[0].project == "acme-network" &&
      google_project_iam_member.gke_host_agent[0].role == "roles/container.hostServiceAgentUser" &&
    google_project_iam_member.gke_host_agent[0].member == "serviceAccount:service-987654321098@container-engine-robot.iam.gserviceaccount.com")
    error_message = "this project's GKE service agent must have the host agent role on the host project"
  }
}

run "network_viewer" {
  assert {
    condition = (google_project_iam_member.cloud_run_network_viewer[0].project == "acme-network" &&
      google_project_iam_member.cloud_run_network_viewer[0].role == "roles/compute.networkViewer" &&
    google_project_iam_member.cloud_run_network_viewer[0].member == "serviceAccount:service-987654321098@serverless-robot-prod.iam.gserviceaccount.com")
    error_message = "this project's Cloud Run service agent must be able to see the host's networks"
  }
}

run "no_network" {
  variables {
    network = null
  }

  assert {
    condition     = length(google_compute_shared_vpc_service_project.this) == 0 && length(google_compute_subnetwork_iam_member.service_agent) == 0 && length(google_project_iam_member.gke_host_agent) == 0 && length(google_project_iam_member.cloud_run_network_viewer) == 0
    error_message = "without a network nothing on a host project is touched"
  }

  assert {
    condition     = length(google_project_service.this) == 5
    error_message = "the APIs are enabled without a network too, so that adding one needs no other change"
  }
}

# No guardrail's: with all of them off the project has it still.
run "default_grants_without_guardrails" {
  variables {
    guardrails = {
      allowed_regions    = ["us-east1"]
      public_ip          = "allowed"
      public_storage     = "allowed"
      identity_keys      = "allowed"
      encryption_at_rest = "optional"
      audit_logs         = "local"
      required_tags      = []
    }
    log_destination = null
  }

  assert {
    condition = (google_org_policy_policy.default_grants.parent == "projects/acme-orders-dev" &&
      google_org_policy_policy.default_grants.name == "projects/acme-orders-dev/policies/iam.automaticIamGrantsForDefaultServiceAccounts" &&
      length(google_org_policy_policy.default_grants.spec) == 1 &&
      length(google_org_policy_policy.default_grants.dry_run_spec) == 0 &&
      google_org_policy_policy.default_grants.spec[0].reset != true &&
      length(google_org_policy_policy.default_grants.spec[0].rules) == 1 &&
      length(google_org_policy_policy.default_grants.spec[0].rules[0].condition) == 0 &&
    google_org_policy_policy.default_grants.spec[0].rules[0].enforce == "TRUE")
    error_message = "no default service account may get a role by itself in this project"
  }
}
