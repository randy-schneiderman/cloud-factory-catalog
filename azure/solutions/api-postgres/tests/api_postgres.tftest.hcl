# What each part looks like is tested in its own module. Here: how they are joined.

mock_provider "azurerm" {
  source = "../../mocks"
}

# Without this the wait for the grant would really be waited.
mock_provider "time" {}

variables {
  context = {
    boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "33333333-3333-3333-3333-333333333333", app = "orders", env = "dev", region = "eastus" }
    naming   = { pattern = "acme-orders-dev-{resource}" }
    tags     = { app = "orders" }
    network = {
      id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev"
      subnets = [
        "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/apps",
        "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/containers",
        "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/data",
      ]
    }
    guardrails = { public_ip = { value = "denied", enforced_by = "cloud" } }
  }
  image      = "registry.example.com/orders:1"
  app_subnet = "containers"
}

run "sign_in" {
  variables {
    variables = { LOG_LEVEL = "info" }
  }

  assert {
    condition = tomap(local.environment) == tomap({
      LOG_LEVEL       = "info"
      AZURE_CLIENT_ID = "77777777-7777-7777-7777-777777777777"
      DATABASE_HOST   = "mockserver.postgres.database.azure.com"
      DATABASE_NAME   = "postgres"
      DATABASE_USER   = "acme-orders-dev-api"
      DATABASE_AUTH   = "entra"
    })
    error_message = "the app must be told where its database is, and to sign in as its own identity with Entra ID"
  }

  assert {
    condition     = output.url == "https://api.mock-00000000.eastus.azurecontainerapps.io" && output.database_host == "mockserver.postgres.database.azure.com" && output.database_name == "postgres" && output.service_identity == "88888888-8888-8888-8888-888888888888"
    error_message = "the outputs must be those of the app, the database and the identity"
  }

  assert {
    condition     = azurerm_resource_group.this.name == "acme-orders-dev-api" && azurerm_resource_group.this.location == "eastus" && azurerm_resource_group.this.tags == tomap({ app = "orders" })
    error_message = "the group must follow the naming pattern and carry the tags"
  }

  assert {
    condition     = length(time_sleep.pull_right) == 0
    error_message = "without a grant there is nothing to wait for"
  }

  assert {
    condition     = jsonencode(module.identity.grants) == "{}"
    error_message = "without a registry the app's identity is given no role by this item"
  }
}

# Every setting with a value that is no default. What reaches the modules is for tests/wiring.yaml.
run "wiring" {
  variables {
    name              = "one"
    image             = "acmeorders.azurecr.io/orders:2"
    registry          = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/images/providers/Microsoft.ContainerRegistry/registries/acmeOrders"
    port              = 3000
    health_path       = "/up"
    size              = "large"
    backup_days       = 20
    high_availability = true
    subnet            = "data"
    variables         = { LOG_LEVEL = "info" }
    private_dns_zones = {
      "privatelink.postgres.database.azure.com" = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns/providers/Microsoft.Network/privateDnsZones/privatelink.postgres.database.azure.com"
    }
  }

  assert {
    condition     = local.subnet_id == "${var.context.network.id}/subnets/data" && local.app_subnet_id == "${var.context.network.id}/subnets/containers"
    error_message = "each subnet must be the one named"
  }

  assert {
    condition     = azurerm_resource_group.this.name == "acme-orders-dev-one" && local.environment.DATABASE_USER == "acme-orders-dev-one"
    error_message = "name must keep two uses apart"
  }

  assert {
    condition     = length(time_sleep.pull_right) == 1 && time_sleep.pull_right[0].create_duration == "2m"
    error_message = "a new grant of AcrPull takes minutes to work, so the app waits for it"
  }

  # A change of either makes the grant anew, and only that makes the wait anew.
  assert {
    condition     = time_sleep.pull_right[0].triggers == tomap({ scope = var.registry, principal_id = "88888888-8888-8888-8888-888888888888" })
    error_message = "the wait must be waited again whenever the grant is changed"
  }

  assert {
    condition     = jsonencode(module.identity.grants) == jsonencode({ registry = { scope = var.registry, role = "AcrPull" } })
    error_message = "the app's identity may pull from the registry, and is given no other role"
  }
}

# The deploy identity can grant nothing there. Azure can add a hash to a registry's host name.
run "registry_elsewhere" {
  variables {
    image    = "acmeimages-a1b2c3.azurecr.io/orders:2"
    registry = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/images/providers/Microsoft.ContainerRegistry/registries/acmeimages"
  }

  assert {
    condition     = local.registry_is_in == false && local.image_host == "acmeimages-a1b2c3.azurecr.io"
    error_message = "the registry's owner grants the role on a registry in another subscription"
  }

  assert {
    condition     = length(time_sleep.pull_right) == 0
    error_message = "where the item grants nothing it must not wait"
  }

  assert {
    condition     = jsonencode(module.identity.grants) == "{}"
    error_message = "there the app's identity is given no role by this item"
  }
}

# Azure's IDs are the same in either case, so this registry is in the boundary's subscription.
run "registry_upper_case" {
  variables {
    context = {
      boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "AbCdEf00-3333-3333-3333-333333333333", app = "orders", env = "dev", region = "eastus" }
      naming   = { pattern = "acme-orders-dev-{resource}" }
      tags     = {}
      network = {
        id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev"
        subnets = [
          "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/apps",
          "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/containers",
        ]
      }
    }
    image    = "acmeorders.azurecr.io/orders:2"
    registry = "/subscriptions/ABCDEF00-3333-3333-3333-333333333333/resourceGroups/images/providers/Microsoft.ContainerRegistry/registries/acmeOrders"
  }

  assert {
    condition     = local.registry_is_in == true && length(time_sleep.pull_right) == 1
    error_message = "the case of the subscription ID must not matter"
  }
}

# The first release where the registry's owner grants the role: a public image makes the identity.
run "public_first_release" {
  variables {
    image       = "mcr.microsoft.com/azuredocs/containerapps-helloworld:latest"
    port        = 80
    health_path = "/"
  }

  assert {
    condition     = output.service_identity == "88888888-8888-8888-8888-888888888888" && local.registry_is_in == false && length(time_sleep.pull_right) == 0
    error_message = "a public image must be taken as it is, and the identity given out for the grant"
  }
}

run "image_elsewhere" {
  command = plan

  variables {
    image    = "acmeimages.example.com/orders:2"
    registry = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/images/providers/Microsoft.ContainerRegistry/registries/acmeimages"
  }

  expect_failures = [azurerm_resource_group.this]
}

run "first_subnet" {
  command = plan

  assert {
    condition     = local.subnet_id == "${var.context.network.id}/subnets/apps"
    error_message = "by default the database's address is in the network's first subnet"
  }
}

# PostgreSQL cuts a name after 63 characters, and the identity's name is the database user.
run "long_name" {
  command = plan

  variables {
    context = {
      boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "33333333-3333-3333-3333-333333333333", app = "orders", env = "dev", region = "eastus" }
      naming   = { pattern = "acme-orders-and-fulfilment-platform-for-the-wholesale-division-{resource}" }
      tags     = {}
      network = {
        id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev"
        subnets = [
          "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/apps",
          "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/containers",
        ]
      }
    }
  }

  assert {
    condition     = length(module.identity_name.value) <= 63
    error_message = "the identity's name must fit a database user"
  }
}

run "subnet" {
  command = plan

  variables {
    app_subnet = "elsewhere"
  }

  expect_failures = [var.app_subnet]
}

run "unknown_subnet" {
  command = plan

  variables {
    subnet = "elsewhere"
  }

  expect_failures = [var.subnet]
}

run "same" {
  command = plan

  variables {
    subnet = "containers"
  }

  expect_failures = [var.subnet]
}

run "same_by_default" {
  command = plan

  variables {
    app_subnet = "apps"
  }

  expect_failures = [var.subnet]
}

run "reserved" {
  command = plan

  variables {
    variables = { DATABASE_HOST = "x" }
  }

  expect_failures = [var.variables]
}

# item.yaml cannot refuse it, since the rules for variables are the same on every cloud.
run "reserved_client_id" {
  command = plan

  variables {
    variables = { AZURE_CLIENT_ID = "x" }
  }

  expect_failures = [azurerm_resource_group.this]
}

run "ha" {
  command = plan

  variables {
    high_availability = true
  }

  expect_failures = [var.size]
}

run "wired" {
  command = plan

  variables {
    size = "huge"
  }

  expect_failures = [var.size]
}
