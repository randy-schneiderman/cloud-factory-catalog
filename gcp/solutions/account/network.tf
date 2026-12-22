# Use of the company's Shared VPC network. Nothing here creates or changes a network.

locals {
  host_project = var.network == null ? null : split("/", var.network.id)[1]

  # Google's own service accounts for this project, named after its number: never the host's.
  service_agents = {
    google_apis = "serviceAccount:${google_project.this.number}@cloudservices.gserviceaccount.com"
    gke         = "serviceAccount:service-${google_project.this.number}@container-engine-robot.iam.gserviceaccount.com"
    cloud_run   = "serviceAccount:service-${google_project.this.number}@serverless-robot-prod.iam.gserviceaccount.com"
  }

  subnet_grants = var.network == null ? {} : { for pair in setproduct(var.network.subnets, ["google_apis", "gke", "cloud_run"]) :
  "${pair[0]}/${pair[1]}" => { subnet = split("/", pair[0]), agent = pair[1] } }
}

# Google refuses a grant to a service agent that does not exist yet. They are made after their API
# is enabled.
resource "time_sleep" "service_agents" {
  create_duration = "60s"

  depends_on = [google_project_service.this]
}

resource "google_compute_shared_vpc_service_project" "this" {
  count = var.network == null ? 0 : 1

  host_project    = local.host_project
  service_project = google_project.this.project_id

  depends_on = [time_sleep.service_agents]
}

resource "google_compute_subnetwork_iam_member" "service_agent" {
  for_each = local.subnet_grants

  project    = local.host_project
  region     = each.value.subnet[3]
  subnetwork = each.value.subnet[5]
  role       = "roles/compute.networkUser"
  member     = local.service_agents[each.value.agent]

  depends_on = [time_sleep.service_agents]
}

# GKE also manages the cluster's part of the host network itself.
resource "google_project_iam_member" "gke_host_agent" {
  count = var.network == null ? 0 : 1

  project = local.host_project
  role    = "roles/container.hostServiceAgentUser"
  member  = local.service_agents.gke

  depends_on = [time_sleep.service_agents]
}
