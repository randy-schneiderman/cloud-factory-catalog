# What each part looks like is tested in its own module. Here: how they are joined.

mock_provider "google" {
  source = "../../mocks"
}

variables {
  context = {
    boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east1" }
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
  image = "registry.example.com/orders:1"
}

run "sign_in" {
  variables {
    variables = { LOG_LEVEL = "info" }
  }

  assert {
    condition = tomap(local.environment) == tomap({
      LOG_LEVEL     = "info"
      DATABASE_HOST = "10.20.0.5"
      DATABASE_NAME = "app"
      DATABASE_USER = "workload@acme-orders-dev.iam"
      DATABASE_AUTH = "iam"
    })
    error_message = "the app must be told where its database is, and to sign in as its own service account by IAM"
  }

  assert {
    condition     = output.url == "https://acme-orders-dev-api-123456789012.us-east1.run.app" && output.database_host == "10.20.0.5" && output.database_name == "app" && output.service_identity == "workload@acme-orders-dev.iam.gserviceaccount.com"
    error_message = "the outputs must be those of the service, the database and the service account"
  }
}

run "first_subnet_of_the_region" {
  command = plan

  assert {
    condition     = local.subnet_id == "projects/acme-network/regions/us-east1/subnetworks/apps"
    error_message = "by default it uses the first subnet in the boundary's region"
  }
}

run "named_subnet" {
  command = plan

  variables {
    subnet = "data"
  }

  assert {
    condition     = local.subnet_id == "projects/acme-network/regions/us-east1/subnetworks/data"
    error_message = "it must use the subnet named, in the boundary's region"
  }
}

run "subnet" {
  command = plan

  variables {
    subnet = "elsewhere"
  }

  expect_failures = [var.subnet]
}

run "no_subnet_in_region" {
  command = plan

  variables {
    context = {
      boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east1" }
      naming   = { pattern = "acme-orders-dev-{resource}" }
      tags     = {}
      network = {
        id      = "projects/acme-network/global/networks/shared-dev"
        subnets = ["projects/acme-network/regions/us-west1/subnetworks/apps"]
      }
    }
  }

  expect_failures = [var.context]
}

run "reserved" {
  command = plan

  variables {
    variables = { DATABASE_HOST = "x" }
  }

  expect_failures = [var.variables]
}

run "wired" {
  command = plan

  variables {
    size = "huge"
  }

  expect_failures = [var.size]
}
