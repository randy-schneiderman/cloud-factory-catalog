module "service_name" {
  source     = "../names"
  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 49
}

locals {
  project = var.context.boundary.cloud_id
  limits = {
    small  = { cpu = "1", memory = "1Gi" }
    medium = { cpu = "1", memory = "2Gi" }
    large  = { cpu = "2", memory = "4Gi" }
  }
}

resource "google_project_service" "this" {
  for_each = toset(["compute.googleapis.com", "run.googleapis.com"])

  project            = local.project
  service            = each.value
  disable_on_destroy = false
}

# Labels come from the provider's default_labels, which the factory sets.
resource "google_cloud_run_v2_service" "this" {
  project  = local.project
  name     = module.service_name.value
  location = var.context.boundary.region

  # Both hold whatever the public_ip guardrail says: only the company network reaches the service,
  # and only a caller with roles/run.invoker gets an answer.
  ingress              = "INGRESS_TRAFFIC_INTERNAL_ONLY"
  invoker_iam_disabled = false
  # The service holds no data. With protection on, one whose very first start failed, say on a wrong
  # image, could never be repaired: Terraform wants to replace it, and the protection refuses.
  deletion_protection = false

  template {
    service_account = var.service_account

    vpc_access {
      egress = "ALL_TRAFFIC"

      network_interfaces {
        subnetwork = var.subnet_id
      }
    }

    containers {
      image = var.image

      ports {
        container_port = var.port
      }

      resources {
        limits = local.limits[var.size]
        # Pay for the CPU only while a request runs. Once limits are set, unset means always.
        cpu_idle = true
      }

      dynamic "env" {
        for_each = var.variables
        content {
          name  = env.key
          value = env.value
        }
      }

      # Four minutes to start, the longest Cloud Run allows.
      startup_probe {
        period_seconds    = 10
        timeout_seconds   = 5
        failure_threshold = 24

        http_get {
          path = var.health_path
          port = var.port
        }
      }

      liveness_probe {
        period_seconds    = 30
        timeout_seconds   = 5
        failure_threshold = 3

        http_get {
          path = var.health_path
          port = var.port
        }
      }
    }
  }

  depends_on = [google_project_service.this]
}

resource "google_cloud_run_v2_service_iam_member" "caller" {
  for_each = toset(var.callers)

  project  = local.project
  location = google_cloud_run_v2_service.this.location
  name     = google_cloud_run_v2_service.this.name
  role     = "roles/run.invoker"
  member   = each.value
}
