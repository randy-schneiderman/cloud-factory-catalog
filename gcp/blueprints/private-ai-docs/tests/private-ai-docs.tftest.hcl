# What each part looks like is tested in its own module. Here: how they are joined, and what the
# app may do.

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
    guardrails = {
      allowed_regions = { value = ["us-east1", "us-west1"], enforced_by = "cloud" }
      public_ip       = { value = "denied", enforced_by = "cloud" }
    }
  }
  image = "registry.example.com/docs:1"
  model = "example-model-1"
}

run "app_is_told" {
  variables {
    variables = { LOG_LEVEL = "info" }
  }

  assert {
    condition = tomap(local.environment) == tomap({
      LOG_LEVEL             = "info"
      DATABASE_HOST         = "10.20.0.5"
      DATABASE_NAME         = "app"
      DATABASE_USER         = "workload@acme-orders-dev.iam"
      DATABASE_AUTH         = "iam"
      SEARCH_ENDPOINT       = "10.20.0.5"
      DOCUMENTS_STORAGE     = "acme-orders-dev-docs-documents-6c353f"
      MODEL                 = "example-model-1"
      EMBEDDING_MODEL       = "gemini-embedding-001"
      GOOGLE_CLOUD_PROJECT  = "acme-orders-dev"
      GOOGLE_CLOUD_LOCATION = "us-east1"
    })
    error_message = "the app must be told where its database, documents and models are, and to use models in the boundary's region"
  }

  assert {
    condition     = output.url == "https://acme-orders-dev-api-123456789012.us-east1.run.app" && output.documents_storage == "acme-orders-dev-docs-documents-6c353f" && output.service_identity == "workload@acme-orders-dev.iam.gserviceaccount.com"
    error_message = "the outputs must be those of the service, the documents bucket and the service account"
  }
}

# protection.yaml lists every resource, so there is no other grant here.
run "app_rights" {
  assert {
    condition     = google_project_iam_member.models.project == "acme-orders-dev" && google_project_iam_member.models.role == "projects/acme-orders-dev/roles/factoryModelUser" && google_project_iam_member.models.member == "serviceAccount:workload@acme-orders-dev.iam.gserviceaccount.com"
    error_message = "the app may only call models, by the role that boundary makes: roles/aiplatform.user could start code as Google's service agent"
  }

  assert {
    condition     = google_storage_bucket_iam_member.app.bucket == "acme-orders-dev-docs-documents-6c353f" && google_storage_bucket_iam_member.app.role == "roles/storage.objectViewer" && google_storage_bucket_iam_member.app.member == "serviceAccount:workload@acme-orders-dev.iam.gserviceaccount.com"
    error_message = "the app only reads documents, in this bucket alone"
  }

  assert {
    condition     = length(google_storage_bucket_iam_member.ingest) == 0
    error_message = "by default no other identity reaches the documents"
  }

  assert {
    condition     = google_project_service.models.project == "acme-orders-dev" && google_project_service.models.service == "aiplatform.googleapis.com" && google_project_service.models.disable_on_destroy == false
    error_message = "the Vertex AI API is enabled, and left on"
  }
}

run "ingest" {
  command = plan

  variables {
    # The same one twice is one grant.
    ingest_identities = [
      "serviceAccount:sync@acme-shop-dev.iam.gserviceaccount.com",
      "serviceAccount:sync@acme-shop-dev.iam.gserviceaccount.com",
    ]
  }

  assert {
    condition = { for member, grant in google_storage_bucket_iam_member.ingest : member => "${grant.bucket} ${grant.role} ${grant.member}" } == {
      "serviceAccount:sync@acme-shop-dev.iam.gserviceaccount.com" = "acme-orders-dev-docs-documents-6c353f roles/storage.objectUser serviceAccount:sync@acme-shop-dev.iam.gserviceaccount.com"
    }
    error_message = "those named may change documents in this bucket, and not the bucket itself"
  }
}

# Every setting with a value of its own, none of them a default, so that one lost or swapped shows.
# wiring.yaml says where each must arrive.
run "settings_arrive" {
  variables {
    name            = "one"
    image           = "registry.example.com/docs:2"
    port            = 3000
    health_path     = "/up"
    size            = "large"
    subnet          = "data"
    variables       = { LOG_LEVEL = "info" }
    callers         = ["group:orders@acme.example"]
    model           = "example-model-2"
    embedding_model = "example-embedding-3"
  }
}

run "another_region" {
  variables {
    context = {
      boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev", app = "orders", env = "dev", region = "us-west1" }
      naming   = { pattern = "acme-orders-dev-{resource}" }
      tags     = {}
      network = {
        id      = "projects/acme-network/global/networks/shared-dev"
        subnets = ["projects/acme-network/regions/us-west1/subnetworks/data"]
      }
    }
  }

  assert {
    condition     = local.environment.GOOGLE_CLOUD_LOCATION == "us-west1"
    error_message = "the location of the models is the boundary's region"
  }
}

run "first_subnet_of_the_region" {
  command = plan

  assert {
    condition     = local.subnet_id == "projects/acme-network/regions/us-east1/subnetworks/apps"
    error_message = "by default it uses the first subnet in the boundary's region"
  }
}

run "refuses_public_callers" {
  command = plan

  variables {
    callers = ["allUsers"]
  }

  expect_failures = [var.callers]
}

run "refuses_people_who_write" {
  command = plan

  variables {
    ingest_identities = ["group:orders@acme.example"]
  }

  expect_failures = [var.ingest_identities]
}

run "refuses_another_location" {
  command = plan

  variables {
    variables = { GOOGLE_CLOUD_LOCATION = "global" }
  }

  expect_failures = [var.variables]
}

run "refuses_what_every_item_sets" {
  command = plan

  variables {
    variables = { MODEL = "x" }
  }

  expect_failures = [var.variables]
}

run "refuses_a_model_path" {
  command = plan

  variables {
    model = "projects/acme/locations/global/publishers/google/models/example"
  }

  expect_failures = [var.model]
}

run "subnet_elsewhere" {
  command = plan

  variables {
    subnet = "elsewhere"
  }

  expect_failures = [var.subnet]
}
