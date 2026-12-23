mock_provider "google" {
  source = "../../mocks"
}

variables {
  context = {
    boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east1" }
    naming   = { pattern = "acme-orders-dev-{resource}" }
    tags     = { app = "orders" }
  }
  name            = "api"
  image           = "registry.example.com/orders:1"
  port            = 3000
  health_path     = "/healthy"
  size            = "small"
  variables       = { LOG_LEVEL = "info", DATABASE_AUTH = "iam" }
  service_account = "acme-orders-dev-api@acme-orders-dev.iam.gserviceaccount.com"
  subnet_id       = "projects/acme-network/regions/us-east1/subnetworks/apps"
}

run "private" {
  assert {
    condition     = google_cloud_run_v2_service.this.ingress == "INGRESS_TRAFFIC_INTERNAL_ONLY"
    error_message = "only the company network may reach the service"
  }

  assert {
    condition     = one(one(google_cloud_run_v2_service.this.template).vpc_access).egress == "ALL_TRAFFIC" && one(one(one(google_cloud_run_v2_service.this.template).vpc_access).network_interfaces).subnetwork == "projects/acme-network/regions/us-east1/subnetworks/apps"
    error_message = "all traffic must leave through the company's subnet"
  }
}

# Turning the check off would let everyone in, as allUsers does.
run "no_callers" {
  assert {
    condition     = length(google_cloud_run_v2_service_iam_member.caller) == 0
    error_message = "unless callers are named, nobody may be let in"
  }

  assert {
    condition     = google_cloud_run_v2_service.this.invoker_iam_disabled == false
    error_message = "callers must sign in"
  }
}

run "callers" {
  variables {
    callers = ["serviceAccount:web@acme-shop-dev.iam.gserviceaccount.com", "group:orders@acme.example"]
  }

  assert {
    condition     = toset([for grant in google_cloud_run_v2_service_iam_member.caller : grant.member]) == toset(["serviceAccount:web@acme-shop-dev.iam.gserviceaccount.com", "group:orders@acme.example"])
    error_message = "exactly the callers named must be let in"
  }

  assert {
    condition     = alltrue([for grant in google_cloud_run_v2_service_iam_member.caller : grant.role == "roles/run.invoker" && grant.name == "acme-orders-dev-api" && grant.location == "us-east1" && grant.project == "acme-orders-dev"])
    error_message = "a caller may call this one service, and nothing else"
  }
}

run "refuses_all_users" {
  command = plan

  variables {
    callers = ["group:orders@acme.example", "allUsers"]
  }

  expect_failures = [var.callers]
}

run "refuses_all_authenticated_users" {
  command = plan

  variables {
    callers = ["allAuthenticatedUsers"]
  }

  expect_failures = [var.callers]
}

run "refuses_a_domain" {
  command = plan

  variables {
    callers = ["domain:acme.example"]
  }

  expect_failures = [var.callers]
}

run "service" {
  assert {
    condition     = google_cloud_run_v2_service.this.name == "acme-orders-dev-api" && google_cloud_run_v2_service.this.project == "acme-orders-dev" && google_cloud_run_v2_service.this.location == "us-east1"
    error_message = "the service must be named by the pattern, in the boundary's project and region"
  }

  assert {
    condition     = google_cloud_run_v2_service.this.deletion_protection == false
    error_message = "with deletion protection, a service whose first start failed could never be replaced"
  }

  assert {
    condition     = one(google_cloud_run_v2_service.this.template).service_account == "acme-orders-dev-api@acme-orders-dev.iam.gserviceaccount.com"
    error_message = "the app must run as its own service account, never the project's default one"
  }

  assert {
    condition     = one(one(google_cloud_run_v2_service.this.template).containers).image == "registry.example.com/orders:1" && one(one(one(google_cloud_run_v2_service.this.template).containers).ports).container_port == 3000
    error_message = "the image and the port must be the ones given"
  }

  assert {
    condition = alltrue([for probe in [
      one(one(one(google_cloud_run_v2_service.this.template).containers).startup_probe),
      one(one(one(google_cloud_run_v2_service.this.template).containers).liveness_probe),
    ] : one(probe.http_get).path == "/healthy" && one(probe.http_get).port == 3000])
    error_message = "both probes must ask the app's own health path and port"
  }

  assert {
    condition     = one(one(one(google_cloud_run_v2_service.this.template).containers).startup_probe).failure_threshold == 24 && one(one(one(google_cloud_run_v2_service.this.template).containers).startup_probe).period_seconds == 10
    error_message = "the app must have four minutes to start"
  }

  assert {
    condition     = tomap({ for entry in one(one(google_cloud_run_v2_service.this.template).containers).env : entry.name => entry.value }) == tomap({ LOG_LEVEL = "info", DATABASE_AUTH = "iam" })
    error_message = "the app must get exactly the variables given"
  }

  assert {
    condition     = output.url == "https://acme-orders-dev-api-123456789012.us-east1.run.app"
    error_message = "url must be the service's address"
  }

  assert {
    condition     = toset([for api in google_project_service.this : api.service]) == toset(["compute.googleapis.com", "run.googleapis.com"]) && alltrue([for api in google_project_service.this : api.disable_on_destroy == false && api.project == "acme-orders-dev"])
    error_message = "the APIs used must be enabled, and left on at destroy"
  }
}

run "small" {
  command = plan

  assert {
    condition     = one(one(one(google_cloud_run_v2_service.this.template).containers).resources).limits == tomap({ cpu = "1", memory = "1Gi" })
    error_message = "small is 1 vCPU and 1 GiB"
  }

  assert {
    condition     = one(one(one(google_cloud_run_v2_service.this.template).containers).resources).cpu_idle == true
    error_message = "the CPU must be paid for only while a request runs"
  }
}

run "medium" {
  command = plan

  variables {
    size = "medium"
  }

  assert {
    condition     = one(one(one(google_cloud_run_v2_service.this.template).containers).resources).limits == tomap({ cpu = "1", memory = "2Gi" })
    error_message = "medium is 1 vCPU and 2 GiB"
  }
}

run "large" {
  command = plan

  variables {
    size = "large"
  }

  assert {
    condition     = one(one(one(google_cloud_run_v2_service.this.template).containers).resources).limits == tomap({ cpu = "2", memory = "4Gi" })
    error_message = "large is 2 vCPU and 4 GiB"
  }
}

# Cloud Run allows 49 characters.
run "long_name" {
  command = plan

  variables {
    context = {
      boundary = { cloud = "gcp", id = "acme-orders-development-01", cloud_id = "acme-orders-development-01", app = "orders", env = "dev", region = "us-east1" }
      naming   = { pattern = "acme-orders-development-01-{resource}-service" }
      tags     = {}
    }
    name = "orders-public-api-01"
  }

  assert {
    condition     = length(google_cloud_run_v2_service.this.name) <= 49 && startswith(google_cloud_run_v2_service.this.name, "acme-orders-development-01-orders-public-")
    error_message = "a long name must be cut to what Cloud Run allows"
  }
}

run "refuses_size" {
  command = plan

  variables {
    size = "huge"
  }

  expect_failures = [var.size]
}

run "refuses_port" {
  command = plan

  variables {
    port = 65536
  }

  expect_failures = [var.port]
}

run "refuses_health_path" {
  command = plan

  variables {
    health_path = "healthy"
  }

  expect_failures = [var.health_path]
}

run "refuses_image" {
  command = plan

  variables {
    image = ""
  }

  expect_failures = [var.image]
}

# Cloud Run sets these itself, and refuses a service that does.
run "refuses_reserved_variable" {
  command = plan

  variables {
    variables = { PORT = "8080" }
  }

  expect_failures = [var.variables]
}

# The project's default account may hold roles/editor.
run "refuses_default_account" {
  command = plan

  variables {
    service_account = "123456789012-compute@developer.gserviceaccount.com"
  }

  expect_failures = [var.service_account]
}

run "refuses_subnet_name" {
  command = plan

  variables {
    subnet_id = "apps"
  }

  expect_failures = [var.subnet_id]
}
