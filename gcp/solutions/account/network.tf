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

# Google makes this service agent at the first deployment to Cloud Run, unless asked before. The
# others come with their API.
resource "google_workload_identity_service_agent" "cloud_run" {
  parent = "projects/${google_project.this.number}/locations/global/serviceProducers/run.googleapis.com"

  depends_on = [google_project_service.this]
}

# Google refuses a grant to a service agent that does not exist yet.
resource "time_sleep" "service_agents" {
  create_duration = "60s"

  depends_on = [google_project_service.this, google_workload_identity_service_agent.cloud_run]
}

# An agent made on request does not get its own role, which Cloud Run needs to work at all.
resource "google_project_iam_member" "cloud_run_agent" {
  project = google_project.this.project_id
  role    = "roles/run.serviceAgent"
  member  = local.service_agents.cloud_run

  depends_on = [time_sleep.service_agents]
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

# Use of a subnet does not let Cloud Run read the network it is in.
resource "google_project_iam_member" "cloud_run_network_viewer" {
  count = var.network == null ? 0 : 1

  project = local.host_project
  role    = "roles/compute.networkViewer"
  member  = local.service_agents.cloud_run

  depends_on = [time_sleep.service_agents]
}
