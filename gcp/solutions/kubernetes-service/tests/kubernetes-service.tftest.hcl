mock_provider "google" {
  source = "../../mocks"
}

variables {
  context = {
    boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev-7f3a", app = "orders", env = "dev", region = "us-east1" }
    naming   = { pattern = "acme-orders-dev-{resource}" }
    tags     = { app = "orders" }
    network = {
      id = "projects/acme-network/global/networks/shared-dev"
      subnets = [
        "projects/acme-network/regions/us-west1/subnetworks/data",
        "projects/acme-network/regions/us-east1/subnetworks/apps",
        "projects/acme-network/regions/us-east1/subnetworks/data",
      ]
    }
    guardrails = { public_ip = { value = "denied", enforced_by = "cloud" } }
  }
  pods_range     = "pods"
  services_range = "services"
}

run "cluster" {
  command = plan

  assert {
    condition     = google_container_cluster.this.enable_autopilot == true
    error_message = "the cluster must be Autopilot"
  }

  assert {
    condition     = google_container_cluster.this.project == "acme-orders-dev-7f3a" && google_container_cluster.this.name == "acme-orders-dev-cluster" && google_container_cluster.this.location == "us-east1"
    error_message = "the cluster must be in the boundary's project and region, with a name from the pattern"
  }

  assert {
    condition     = google_container_cluster.this.deletion_protection == true
    error_message = "Terraform must not be able to delete the cluster"
  }

  assert {
    condition     = google_container_cluster.this.release_channel[0].channel == "REGULAR"
    error_message = "Google must keep the cluster up to date, on the regular channel"
  }

  assert {
    condition     = google_container_cluster.this.master_auth[0].client_certificate_config[0].issue_client_certificate == false
    error_message = "no client certificate: it would be a long-lived key"
  }
}

run "logs" {
  command = plan

  assert {
    condition     = toset(google_container_cluster.this.logging_config[0].enable_components) == toset(["SYSTEM_COMPONENTS", "WORKLOADS"])
    error_message = "the logs of the system and of the apps must be kept"
  }
}

run "private" {
  command = plan

  assert {
    condition     = google_container_cluster.this.private_cluster_config[0].enable_private_nodes == true
    error_message = "nodes must have no public address"
  }

  assert {
    condition     = google_container_cluster.this.private_cluster_config[0].enable_private_endpoint == true
    error_message = "the control plane must have no public address"
  }

  assert {
    condition     = google_container_cluster.this.control_plane_endpoints_config[0].dns_endpoint_config[0].allow_external_traffic == false
    error_message = "the control plane's DNS name must not let anyone in: it answers on the internet"
  }

  assert {
    condition     = google_container_cluster.this.control_plane_endpoints_config[0].dns_endpoint_config[0].enable_k8s_tokens_via_dns != true && google_container_cluster.this.control_plane_endpoints_config[0].dns_endpoint_config[0].enable_k8s_certs_via_dns != true
    error_message = "the DNS name must take no Kubernetes token or certificate, which would go around the IAM sign-in"
  }

  assert {
    condition     = length(google_container_cluster.this.private_cluster_config[0].master_global_access_config) == 0
    error_message = "the control plane must answer in the cluster's own region only"
  }

  assert {
    condition     = length(google_container_cluster.this.master_authorized_networks_config) == 1 && length(google_container_cluster.this.master_authorized_networks_config[0].cidr_blocks) == 0
    error_message = "the list of who may reach the control plane must be on, and empty by default"
  }

  assert {
    condition     = google_container_cluster.this.master_authorized_networks_config[0].gcp_public_cidrs_access_enabled == false && google_container_cluster.this.master_authorized_networks_config[0].private_endpoint_enforcement_enabled == true
    error_message = "the list must hold for private addresses too, and let no public address of Google Cloud in"
  }
}

run "network" {
  command = plan

  assert {
    condition     = google_container_cluster.this.network == "projects/acme-network/global/networks/shared-dev" && google_container_cluster.this.subnetwork == "projects/acme-network/regions/us-east1/subnetworks/apps"
    error_message = "the cluster must be in the first subnet of the boundary's region"
  }

  assert {
    condition     = google_container_cluster.this.ip_allocation_policy[0].cluster_secondary_range_name == "pods" && google_container_cluster.this.ip_allocation_policy[0].services_secondary_range_name == "services"
    error_message = "both ranges must be passed by name, each in its own place"
  }

  assert {
    condition     = data.google_compute_subnetwork.this.project == "acme-network" && data.google_compute_subnetwork.this.region == "us-east1" && data.google_compute_subnetwork.this.name == "apps"
    error_message = "the ranges must be looked up on the cluster's own subnet, in the host project"
  }
}

run "nodes" {
  assert {
    condition     = google_container_cluster.this.cluster_autoscaling[0].auto_provisioning_defaults[0].service_account == "workload@acme-orders-dev.iam.gserviceaccount.com"
    error_message = "nodes must run as their own service account, not as the project's default one"
  }

  assert {
    condition     = toset(google_container_cluster.this.cluster_autoscaling[0].auto_provisioning_defaults[0].oauth_scopes) == toset(["https://www.googleapis.com/auth/cloud-platform"])
    error_message = "the nodes' roles must be their only limit: narrower scopes would stop them from pulling images or writing metrics"
  }

  assert {
    condition     = google_project_iam_member.nodes.project == "acme-orders-dev-7f3a" && google_project_iam_member.nodes.role == "roles/container.defaultNodeServiceAccount" && google_project_iam_member.nodes.member == "serviceAccount:workload@acme-orders-dev.iam.gserviceaccount.com" && length(google_project_iam_member.nodes.condition) == 0
    error_message = "the nodes' account must have the one role that Google asks for"
  }
}

run "deployers_none" {
  command = plan

  assert {
    condition     = length(google_project_iam_member.deployer) == 0
    error_message = "by default nobody may deploy into the cluster"
  }
}

run "deployers" {
  variables {
    deployers = [
      "serviceAccount:runner@acme-shop-dev.iam.gserviceaccount.com",
      "principal://iam.googleapis.com/projects/123456789012/locations/global/workloadIdentityPools/runners/subject/7654321:dev",
    ]
  }

  assert {
    condition = toset([for grant in google_project_iam_member.deployer : "${grant.project} ${grant.role} ${grant.member} ${length(grant.condition)}"]) == toset([
      "acme-orders-dev-7f3a roles/container.developer serviceAccount:runner@acme-shop-dev.iam.gserviceaccount.com 0",
      "acme-orders-dev-7f3a roles/container.developer principal://iam.googleapis.com/projects/123456789012/locations/global/workloadIdentityPools/runners/subject/7654321:dev 0",
    ])
    error_message = "each of deployers, and nobody else, may work on what is in the cluster, and not on the cluster itself"
  }
}

run "people_deploy" {
  command = plan

  variables {
    deployers = ["user:kim@acme.example"]
  }

  expect_failures = [var.deployers]
}

run "long_name" {
  command = plan

  variables {
    context = {
      boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev-7f3a", app = "orders", env = "dev", region = "us-east1" }
      naming   = { pattern = "acme-customer-orders-develop-{resource}" }
      tags     = {}
      network = {
        id      = "projects/acme-network/global/networks/shared-dev"
        subnets = ["projects/acme-network/regions/us-east1/subnetworks/apps"]
      }
    }
    name = "payments-platform"
  }

  assert {
    condition     = length(google_container_cluster.this.name) == 40 && startswith(google_container_cluster.this.name, "acme-customer-orders-develop-")
    error_message = "a long name must be cut to the 40 characters Google allows, and no shorter"
  }
}

run "workload" {
  variables {
    name            = "one"
    namespace       = "shop"
    service_account = "web"
  }

  # A number of its own: the project's ID must not end up in its place.
  override_data {
    target = data.google_project.this
    values = { number = "987654321098" }
  }

  assert {
    condition     = google_storage_bucket_iam_member.workload.member == "principal://iam.googleapis.com/projects/987654321098/locations/global/workloadIdentityPools/acme-orders-dev-7f3a.svc.id.goog/subject/ns/shop/sa/web"
    error_message = "only the one Kubernetes service account in the one namespace may get the grant"
  }

  assert {
    condition     = google_storage_bucket_iam_member.workload.role == "roles/storage.objectUser" && google_storage_bucket_iam_member.workload.bucket == module.backend.bucket && length(google_storage_bucket_iam_member.workload.condition) == 0
    error_message = "the workload may read and write objects, in the backend bucket alone"
  }

  assert {
    condition     = output.workload_identity == google_storage_bucket_iam_member.workload.member
    error_message = "workload_identity must be the principal that has the grant"
  }

  assert {
    condition     = output.backend_storage == "acme-orders-dev-one-${substr(sha256("acme-orders-dev-7f3a"), 0, 6)}" && output.cluster_name == "acme-orders-dev-one" && output.cluster_endpoint == "https://10.20.0.2"
    error_message = "the outputs must be the bucket's name, the cluster's name and its private address"
  }
}

run "apis" {
  command = plan

  assert {
    condition     = toset(keys(google_project_service.this)) == toset(["cloudresourcemanager.googleapis.com", "compute.googleapis.com", "container.googleapis.com"]) && alltrue([for api in google_project_service.this : api.disable_on_destroy == false && api.project == "acme-orders-dev-7f3a"])
    error_message = "it must enable the APIs it uses in its own project, and leave them on when it goes"
  }
}

# Every setting away from its default. tests/wiring.yaml looks into the modules in this run.
run "wiring" {
  state_key = "wiring"

  variables {
    name            = "billing"
    namespace       = "shop"
    service_account = "web"
    subnet          = "data"
    pods_range      = "gke-pods"
    services_range  = "gke-services"
    api_clients     = ["10.8.0.0/24", "192.168.7.9/16"]
    deployers       = ["serviceAccount:runner@acme-shop-dev.iam.gserviceaccount.com"]
  }

  override_data {
    target = data.google_compute_subnetwork.this
    values = { secondary_ip_range = [
      { range_name = "gke-services", ip_cidr_range = "10.60.0.0/20" },
      { range_name = "gke-pods", ip_cidr_range = "10.64.0.0/14" },
    ] }
  }

  assert {
    condition     = google_container_cluster.this.subnetwork == "projects/acme-network/regions/us-east1/subnetworks/data" && data.google_compute_subnetwork.this.name == "data"
    error_message = "it must use the subnet named, in the boundary's region"
  }

  assert {
    condition     = google_container_cluster.this.ip_allocation_policy[0].cluster_secondary_range_name == "gke-pods" && google_container_cluster.this.ip_allocation_policy[0].services_secondary_range_name == "gke-services"
    error_message = "it must use the ranges named"
  }

  assert {
    condition     = toset(google_container_cluster.this.master_authorized_networks_config[0].cidr_blocks[*].cidr_block) == toset(["10.8.0.0/24", "192.168.0.0/16"])
    error_message = "the ranges in api_clients, and no others, may reach the control plane, written as Google writes them"
  }
}

# The words of these refusals are in protection.yaml.
run "missing_range" {
  command = plan

  variables {
    services_range = "lost"
  }

  expect_failures = [data.google_compute_subnetwork.this]
}

run "public_api_client" {
  command = plan

  variables {
    api_clients = ["0.0.0.0/0"]
  }

  expect_failures = [var.api_clients]
}

run "unknown_subnet" {
  command = plan

  variables {
    subnet = "elsewhere"
  }

  expect_failures = [var.subnet]
}
