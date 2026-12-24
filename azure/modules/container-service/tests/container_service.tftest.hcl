mock_provider "azurerm" {
  source = "../../mocks"
}

variables {
  context = {
    boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "33333333-3333-3333-3333-333333333333", app = "orders", env = "dev", region = "eastus" }
    naming   = { pattern = "acme-orders-dev-{resource}" }
    tags     = { app = "orders", owner = "team-orders" }
  }
  resource_group = "acme-orders-dev-api"
  name           = "api"
  image          = "registry.example.com/orders:1"
  port           = 3000
  health_path    = "/healthy"
  size           = "small"
  variables      = { LOG_LEVEL = "info", DATABASE_AUTH = "entra" }
  identity_id    = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/acme-orders-dev-api/providers/Microsoft.ManagedIdentity/userAssignedIdentities/acme-orders-dev-api"
  network_id     = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev"
  app_subnet_id  = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/containers"
}

run "private" {
  assert {
    condition     = azurerm_container_app_environment.this.internal_load_balancer_enabled == true && azurerm_container_app_environment.this.public_network_access == "Disabled"
    error_message = "the environment must have no public way in"
  }

  assert {
    condition     = azurerm_container_app_environment.this.infrastructure_subnet_id == var.app_subnet_id
    error_message = "the environment must be in the subnet given"
  }

  # A subnet delegated to Microsoft.App/environments only takes an environment with profiles.
  assert {
    condition     = one(azurerm_container_app_environment.this.workload_profile).name == "Consumption" && one(azurerm_container_app_environment.this.workload_profile).workload_profile_type == "Consumption" && azurerm_container_app.this.workload_profile_name == "Consumption"
    error_message = "the environment and the app must use the Consumption workload profile"
  }
}

run "ingress" {
  assert {
    condition     = azurerm_container_app.this.ingress[0].external_enabled == true
    error_message = "without this only other apps of the same environment could call the app"
  }

  assert {
    condition     = azurerm_container_app.this.ingress[0].allow_insecure_connections == false
    error_message = "HTTPS only"
  }

  assert {
    condition     = azurerm_container_app.this.ingress[0].target_port == 3000 && one(azurerm_container_app.this.ingress[0].traffic_weight).latest_revision == true && one(azurerm_container_app.this.ingress[0].traffic_weight).percentage == 100
    error_message = "all requests must go to the app's port on its latest revision"
  }

  assert {
    condition     = output.url == "https://api.mock-00000000.eastus.azurecontainerapps.io"
    error_message = "url must be the app's address, with HTTPS"
  }
}

run "dns" {
  assert {
    condition     = azurerm_private_dns_zone.this.name == "mock-00000000.eastus.azurecontainerapps.io"
    error_message = "the zone must be the environment's own domain, never a shared one"
  }

  assert {
    condition     = azurerm_private_dns_a_record.apps.name == "*" && azurerm_private_dns_a_record.apps.records == toset(["10.20.1.4"]) && azurerm_private_dns_a_record.apps.private_dns_zone_id == azurerm_private_dns_zone.this.id
    error_message = "every name in the domain must lead to the environment's private address"
  }

  assert {
    condition     = azurerm_private_dns_zone_virtual_network_link.this.virtual_network_id == var.network_id && azurerm_private_dns_zone_virtual_network_link.this.private_dns_zone_id == azurerm_private_dns_zone.this.id && azurerm_private_dns_zone_virtual_network_link.this.registration_enabled == false
    error_message = "the zone must be linked to the company's network, without registering its machines"
  }
}

run "app" {
  assert {
    condition     = azurerm_container_app.this.name == "acme-orders-dev-api" && azurerm_container_app.this.resource_group_name == "acme-orders-dev-api" && azurerm_container_app.this.container_app_environment_id == azurerm_container_app_environment.this.id && azurerm_container_app.this.revision_mode == "Single"
    error_message = "the app must be named by the pattern and run in this environment"
  }

  assert {
    condition     = azurerm_container_app.this.identity[0].type == "UserAssigned" && azurerm_container_app.this.identity[0].identity_ids == toset([var.identity_id])
    error_message = "the app must run as the identity given, and no other"
  }

  assert {
    condition     = one(azurerm_container_app.this.template[0].container).image == "registry.example.com/orders:1" && tomap({ for entry in one(azurerm_container_app.this.template[0].container).env : entry.name => entry.value }) == tomap({ LOG_LEVEL = "info", DATABASE_AUTH = "entra" })
    error_message = "the app must get the image and exactly the variables given"
  }

  assert {
    condition = alltrue([for probe in concat(
      one(azurerm_container_app.this.template[0].container).startup_probe[*],
      one(azurerm_container_app.this.template[0].container).readiness_probe[*],
      one(azurerm_container_app.this.template[0].container).liveness_probe[*],
    ) : probe.transport == "HTTP" && probe.path == "/healthy" && probe.port == 3000])
    error_message = "every probe must ask the app's own health path and port"
  }

  assert {
    condition     = one(one(azurerm_container_app.this.template[0].container).startup_probe).interval_seconds * one(one(azurerm_container_app.this.template[0].container).startup_probe).failure_count_threshold == 240 && length(one(azurerm_container_app.this.template[0].container).readiness_probe) == 1 && length(one(azurerm_container_app.this.template[0].container).liveness_probe) == 1
    error_message = "the app must have four minutes to start, and be checked after that"
  }

  assert {
    condition     = one(azurerm_container_app.this.template).min_replicas == 0 && one(azurerm_container_app.this.template).max_replicas == 10
    error_message = "the app must run no copy without requests, and at most 10"
  }

  assert {
    condition     = one(one(azurerm_container_app.this.template[0].container).startup_probe).timeout == 5 && one(one(azurerm_container_app.this.template[0].container).liveness_probe).failure_count_threshold == 3
    error_message = "a first answer may take 5 seconds, and three failed checks in a row restart the app"
  }
}

run "tags" {
  assert {
    condition = alltrue([for tags in [
      azurerm_container_app_environment.this.tags,
      azurerm_container_app.this.tags,
      azurerm_private_dns_zone.this.tags,
      azurerm_private_dns_a_record.apps.tags,
      azurerm_private_dns_zone_virtual_network_link.this.tags,
    ] : tags == tomap({ app = "orders", owner = "team-orders" })])
    error_message = "everything must carry the boundary's tags"
  }

  assert {
    condition     = azurerm_container_app_environment.this.infrastructure_resource_group_name == "acme-orders-dev-api_managed" && azurerm_container_app_environment.this.location == "eastus"
    error_message = "the group that Azure makes must follow the naming pattern"
  }
}

# Sent to Azure Monitor, so that no workspace key is needed.
run "logs" {
  assert {
    condition     = azurerm_container_app_environment.this.logs_destination == "azure-monitor" && azurerm_container_app_environment.this.log_analytics_workspace_id == null
    error_message = "logs must go through Azure Monitor, without a shared key"
  }
}

run "small" {
  command = plan

  assert {
    condition     = one(azurerm_container_app.this.template[0].container).cpu == 0.5 && one(azurerm_container_app.this.template[0].container).memory == "1Gi"
    error_message = "small is 0.5 vCPU and 1 GiB"
  }
}

run "medium" {
  command = plan

  variables {
    size = "medium"
  }

  assert {
    condition     = one(azurerm_container_app.this.template[0].container).cpu == 1 && one(azurerm_container_app.this.template[0].container).memory == "2Gi"
    error_message = "medium is 1 vCPU and 2 GiB"
  }
}

run "large" {
  command = plan

  variables {
    size = "large"
  }

  assert {
    condition     = one(azurerm_container_app.this.template[0].container).cpu == 2 && one(azurerm_container_app.this.template[0].container).memory == "4Gi"
    error_message = "large is 2 vCPU and 4 GiB"
  }
}

# An app's name has at most 32 characters, no capitals and no two hyphens in a row.
run "registry" {
  variables {
    registry_server = "acme.azurecr.io"
  }

  assert {
    condition     = one(azurerm_container_app.this.registry).server == "acme.azurecr.io" && one(azurerm_container_app.this.registry).identity == var.identity_id
    error_message = "the app must pull its image as its own identity"
  }
}

run "public_image" {
  command = plan

  assert {
    condition     = length(azurerm_container_app.this.registry) == 0
    error_message = "without a registry the app must sign in to none"
  }
}

run "refuses_other_registry" {
  command = plan

  variables {
    registry_server = "registry.example.com"
  }

  expect_failures = [var.registry_server]
}

run "awkward_name" {
  command = plan

  variables {
    context = {
      boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "33333333-3333-3333-3333-333333333333", app = "orders", env = "dev", region = "eastus" }
      naming   = { pattern = "Acme-Orders-Development-{resource}" }
      tags     = {}
    }
    name = "public--api--orders"
  }

  assert {
    condition     = can(regex("^acme-orders-development-p[a-z]*-[0-9a-f]{6}$", azurerm_container_app.this.name)) && length(azurerm_container_app.this.name) <= 32
    error_message = "a name must be made to fit what Container Apps accepts, got ${azurerm_container_app.this.name}"
  }

  assert {
    condition     = azurerm_container_app_environment.this.name == "acme-orders-development-public-api-orders"
    error_message = "got ${azurerm_container_app_environment.this.name}"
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
    port = 80.5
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

# Container Apps sets these itself. The identity ones lead to the app's tokens.
run "refuses_platform_variables" {
  command = plan

  variables {
    variables = { IDENTITY_ENDPOINT = "http://example.com" }
  }

  expect_failures = [var.variables]
}

run "refuses_platform_prefix" {
  command = plan

  variables {
    variables = { CONTAINER_APP_NAME = "x" }
  }

  expect_failures = [var.variables]
}

run "refuses_subnet_name" {
  command = plan

  variables {
    app_subnet_id = "containers"
  }

  expect_failures = [var.app_subnet_id]
}

run "refuses_subnet_as_network" {
  command = plan

  variables {
    network_id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/containers"
  }

  expect_failures = [var.network_id]
}
