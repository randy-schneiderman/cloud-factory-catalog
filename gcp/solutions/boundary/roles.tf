# What the deploy identity may do in the project, and what it may never do.

locals {
  # Before adding a role, here or to grantable_roles, check two things. It must hold nothing that
  # could change log sinks, organization policies, custom roles, workload identity pools, deny
  # policies, the state bucket or access to service accounts. And it must not start code that runs as
  # one of Google's own service agents, which may hold any of these: roles/aiplatform.user does, with
  # its custom training jobs. An agent is under neither the conditions nor the deny policy below.
  deploy_roles = [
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
  ]

  # What it may grant on the project, to itself too. So never a role that could do any of the above,
  # or one that reads storage: on the project it would read the state too. Items grant those on their
  # own bucket.
  grantable_roles = [
    "roles/cloudsql.client",
    "roles/cloudsql.instanceUser",
    local.model_role,
    "roles/bigquery.dataEditor",
    "roles/bigquery.jobUser",
    "roles/logging.logWriter",
    "roles/monitoring.metricWriter",
    "roles/container.defaultNodeServiceAccount",
    "roles/container.developer",
  ]

  # Spelled out, so that the condition is known before the role is made.
  model_role_id = "factoryModelUser"
  model_role    = "projects/${local.project}/roles/${local.model_role_id}"

  # Google accepts only some permissions here. The README says who checks this list, and when.
  denied = [
    {
      description = "No change to who may use a service account, to the account itself, and no keys"
      permissions = [
        "iam.googleapis.com/serviceAccountKeys.create",
        "iam.googleapis.com/serviceAccounts.disable",
        "iam.googleapis.com/serviceAccounts.setIamPolicy",
        "iam.googleapis.com/serviceAccounts.update",
      ]
    },
    {
      description = "No change to who may sign in from outside"
      permissions = [
        "iam.googleapis.com/workloadIdentityPoolProviders.create",
        "iam.googleapis.com/workloadIdentityPoolProviders.delete",
        "iam.googleapis.com/workloadIdentityPoolProviders.update",
        "iam.googleapis.com/workloadIdentityPools.create",
        "iam.googleapis.com/workloadIdentityPools.delete",
        "iam.googleapis.com/workloadIdentityPools.update",
      ]
    },
    {
      description = "No change to custom roles"
      permissions = [
        "iam.googleapis.com/roles.delete",
        "iam.googleapis.com/roles.update",
      ]
    },
    {
      description = "No change to where logs go"
      permissions = [
        "logging.googleapis.com/sinks.create",
        "logging.googleapis.com/sinks.delete",
        "logging.googleapis.com/sinks.update",
      ]
    },
    {
      description = "No change to organization policies"
      permissions = [
        "orgpolicy.googleapis.com/policies.create",
        "orgpolicy.googleapis.com/policies.delete",
        "orgpolicy.googleapis.com/policies.update",
        "orgpolicy.googleapis.com/policy.set",
      ]
    },
    {
      # Turning Compute Engine off and on may make its default service account anew, with
      # roles/editor in an older organization, and the deploy identity could then use it.
      description = "APIs may be turned on, not off"
      permissions = [
        "serviceusage.googleapis.com/consumerpolicy.update",
        "serviceusage.googleapis.com/services.disable",
      ]
    },
  ]

  subnets = var.network == null ? {} : { for subnet in var.network.subnets : subnet => split("/", subnet) }
}

resource "google_project_iam_member" "deploy" {
  for_each = toset(local.deploy_roles)

  project = local.project
  role    = each.key
  member  = local.deploy_member
}

# For apps that call Vertex AI models. The deploy identity may grant it.
resource "google_project_iam_custom_role" "model_user" {
  project     = local.project
  role_id     = local.model_role_id
  title       = "Factory model user"
  description = "Calls Vertex AI models, and nothing else."
  permissions = ["aiplatform.endpoints.predict"]

  depends_on = [google_project_service.this]
}

# For the deploy identity itself: Google lists each Private Service Connect endpoint in Service
# Directory, as whoever makes the endpoint. Not among grantable_roles.
resource "google_project_iam_custom_role" "endpoint_user" {
  project     = local.project
  role_id     = "factoryEndpointUser"
  title       = "Factory endpoint user"
  description = "Lists Private Service Connect endpoints in Service Directory, and nothing else."
  permissions = [
    "servicedirectory.namespaces.create",
    "servicedirectory.namespaces.delete",
    "servicedirectory.services.create",
    "servicedirectory.services.delete",
  ]

  depends_on = [google_project_service.this]
}

resource "google_project_iam_member" "endpoints" {
  project = local.project
  role    = google_project_iam_custom_role.endpoint_user.name
  member  = local.deploy_member
}

resource "google_project_iam_member" "storage" {
  project = local.project
  role    = "roles/storage.admin"
  member  = local.deploy_member

  condition {
    title       = "Not the state bucket"
    description = "Every bucket but the state bucket, and nothing in that one."
    expression  = "resource.name != \"projects/_/buckets/${var.state_bucket}\" && !resource.name.startsWith(\"projects/_/buckets/${var.state_bucket}/\")"
  }
}

resource "google_project_iam_member" "grants" {
  project = local.project
  role    = "roles/resourcemanager.projectIamAdmin"
  member  = local.deploy_member

  condition {
    title       = "Only roles for workloads"
    description = "May grant and remove only the roles listed."
    expression  = "api.getAttribute(\"iam.googleapis.com/modifiedGrantsByRole\", []).hasOnly([${join(", ", [for role in local.grantable_roles : "\"${role}\""])}])"
  }
}

# A denial wins over every role, whoever grants it. Most of this no role above holds anyway: the
# policy keeps it so if one is added, here or by hand. The last rule does take something away.
resource "google_iam_deny_policy" "deploy" {
  parent       = urlencode("cloudresourcemanager.googleapis.com/projects/${local.project}")
  name         = "factory-deploy"
  display_name = "Limits of the factory's deploy identity"

  dynamic "rules" {
    for_each = local.denied

    content {
      description = rules.value.description

      deny_rule {
        denied_principals  = ["principal://iam.googleapis.com/projects/-/serviceAccounts/${google_service_account.deploy.email}"]
        denied_permissions = rules.value.permissions
      }
    }
  }

  depends_on = [google_project_service.this]
}

# The only right on the host project: to put things in these subnets.
resource "google_compute_subnetwork_iam_member" "deploy" {
  for_each = local.subnets

  project    = each.value[1]
  region     = each.value[3]
  subnetwork = each.value[5]
  role       = "roles/compute.networkUser"
  member     = local.deploy_member
}
