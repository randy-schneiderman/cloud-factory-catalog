locals {
  project = var.context.boundary.cloud_id
  region  = var.context.boundary.region

  # The validations of context and subnet make sure that there is one.
  subnet_id = [for subnet in var.context.network.subnets : subnet
    if split("/", subnet)[3] == local.region
  && (var.subnet == null || split("/", subnet)[5] == var.subnet)][0]
  subnet = split("/", local.subnet_id)

  # One Kubernetes service account in one namespace. The pool is the project's, not the cluster's.
  workload = join("/", [
    "principal://iam.googleapis.com/projects/${data.google_project.this.number}/locations/global",
    "workloadIdentityPools/${local.project}.svc.id.goog",
    "subject/ns/${var.namespace}/sa/${var.service_account}",
  ])
}

data "google_project" "this" {
  project_id = local.project
}

# Read before anything is made: Google would refuse the cluster only after the rest is there.
data "google_compute_subnetwork" "this" {
  project = local.subnet[1]
  region  = local.subnet[3]
  name    = local.subnet[5]

  lifecycle {
    postcondition {
      condition     = length(setsubtract([var.pods_range, var.services_range], self.secondary_ip_range[*].range_name)) == 0
      error_message = "The subnet ${local.subnet[5]} has no secondary range named ${join(" or ", setsubtract([var.pods_range, var.services_range], self.secondary_ip_range[*].range_name))}. It has: ${length(self.secondary_ip_range) == 0 ? "none" : join(", ", self.secondary_ip_range[*].range_name)}. The network team adds one for pods and one for services; name them in pods_range and services_range."
    }

    postcondition {
      condition     = var.pods_range != var.services_range
      error_message = "pods_range and services_range must be two different ranges."
    }
  }
}

resource "google_project_service" "this" {
  for_each = toset(["cloudresourcemanager.googleapis.com", "compute.googleapis.com", "container.googleapis.com"])

  project            = local.project
  service            = each.value
  disable_on_destroy = false
}

module "cluster_name" {
  source     = "../../modules/names"
  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 40
}

# What the nodes run as. Without it they would run as the project's default service account.
module "nodes" {
  source  = "../../modules/workload-identity"
  context = var.context
  name    = "${var.name}-nodes"
}

# The least a node needs, by Google's word: to write logs and metrics.
resource "google_project_iam_member" "nodes" {
  project = local.project
  role    = "roles/container.defaultNodeServiceAccount"
  member  = module.nodes.member

  depends_on = [google_project_service.this]
}

module "backend" {
  source  = "../../modules/object-store"
  context = var.context
  name    = var.name
}

# Labels come from the provider's default_labels, which the factory sets.
resource "google_container_cluster" "this" {
  project    = local.project
  name       = module.cluster_name.value
  location   = local.region
  network    = var.context.network.id
  subnetwork = local.subnet_id

  enable_autopilot = true
  # Stops Terraform only: Google has no such setting on a cluster.
  deletion_protection = true

  release_channel {
    channel = "REGULAR"
  }

  ip_allocation_policy {
    cluster_secondary_range_name  = var.pods_range
    services_secondary_range_name = var.services_range
  }

  # No public address, whatever the guardrail public_ip says.
  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = true
  }

  # The DNS name answers on the internet, behind an IAM sign-in. Nobody gets in there.
  control_plane_endpoints_config {
    dns_endpoint_config {
      allow_external_traffic = false
    }
  }

  # With no range listed, only the cluster's own addresses may reach the control plane.
  master_authorized_networks_config {
    gcp_public_cidrs_access_enabled      = false
    private_endpoint_enforcement_enabled = true

    dynamic "cidr_blocks" {
      # 10.8.0.7/24 as 10.8.0.0/24, which is how Google keeps it.
      for_each = toset([for range in var.api_clients : cidrsubnet(range, 0, 0)])

      content {
        cidr_block = cidr_blocks.value
      }
    }
  }

  master_auth {
    client_certificate_config {
      issue_client_certificate = false
    }
  }

  logging_config {
    enable_components = ["SYSTEM_COMPONENTS", "WORKLOADS"]
  }

  # On Autopilot this is where the nodes' service account is set.
  cluster_autoscaling {
    auto_provisioning_defaults {
      service_account = module.nodes.email
      oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]
    }
  }

  # The nodes' role comes first, so that they work from the start. All of these also put the cluster
  # first in a removal: it stops there, with the nodes' account and the bucket still in place.
  depends_on = [
    google_project_service.this,
    google_project_iam_member.nodes,
    module.nodes,
    module.backend,
    data.google_compute_subnetwork.this,
  ]
}

# On this bucket alone. Google makes the pool that the principal is in with the project's first
# cluster, and refuses the grant before that.
resource "google_storage_bucket_iam_member" "workload" {
  bucket = module.backend.bucket
  role   = "roles/storage.objectUser"
  member = local.workload

  depends_on = [google_container_cluster.this]
}

# What is in the cluster, not the cluster itself. Google grants this on the project, so it counts for
# every cluster there.
resource "google_project_iam_member" "deployer" {
  for_each = toset(var.deployers)

  project = local.project
  role    = "roles/container.developer"
  member  = each.value

  depends_on = [google_container_cluster.this]
}
