# The modules have tests of their own. Here: what this item makes itself and how the parts are joined.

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
  image         = "registry.example.com/docs:1"
  app_subnet    = "containers"
  model         = "example-model"
  model_version = "2000-01-01"
}

run "defaults" {
  assert {
    condition = (azurerm_cognitive_account.this.kind == "OpenAI" &&
      azurerm_cognitive_account.this.local_auth_enabled == false &&
      azurerm_cognitive_account.this.public_network_access_enabled == false &&
    length(azurerm_cognitive_account.this.network_acls) == 0)
    error_message = "Azure OpenAI must take no keys and have no public way in"
  }

  assert {
    condition     = length(azurerm_cognitive_account.this.identity) == 0 && length(azurerm_search_service.this.identity) == 0
    error_message = "neither Azure OpenAI nor search has an identity that could be given rights"
  }

  assert {
    condition = jsonencode(terraform_data.documents.triggers_replace) == jsonencode({
      resource_group_name  = "acme-orders-dev-docs"
      location             = "eastus"
      storage_account_name = module.documents.name
      container_name       = "documents"
    })
    error_message = "a change that would replace the documents' account or container replaces the guard, which refuses"
  }

  assert {
    condition = (azurerm_search_service.this.local_authentication_enabled == false &&
      azurerm_search_service.this.public_network_access_enabled == false &&
    azurerm_search_service.this.network_rule_bypass_option == "None")
    error_message = "AI Search must take no keys, have no public way in and let no trusted service past"
  }

  assert {
    condition = (azurerm_storage_account_network_rules.this.default_action == "Deny" &&
      azurerm_storage_account_network_rules.this.bypass == toset(["None"]) &&
      azurerm_storage_account_network_rules.this.storage_account_id == module.documents.id &&
    azurerm_storage_container.documents.container_access_type == "private")
    error_message = "the documents must have no public way in, not even for trusted services"
  }

  assert {
    condition = (azurerm_cognitive_deployment.chat.sku[0].name == "Standard" &&
    azurerm_cognitive_deployment.embedding.sku[0].name == "Standard")
    error_message = "only Standard keeps the processing in the region"
  }

  assert {
    condition = (azurerm_cognitive_deployment.chat.name == "example-model" &&
      azurerm_cognitive_deployment.chat.model[0].format == "OpenAI" &&
      azurerm_cognitive_deployment.chat.model[0].name == "example-model" &&
      azurerm_cognitive_deployment.chat.model[0].version == "2000-01-01" &&
      azurerm_cognitive_deployment.embedding.name == "text-embedding-3-large" &&
      azurerm_cognitive_deployment.embedding.model[0].name == "text-embedding-3-large" &&
      azurerm_cognitive_deployment.embedding.model[0].version == "1" &&
      azurerm_cognitive_deployment.chat.version_upgrade_option == "NoAutoUpgrade" &&
      azurerm_cognitive_deployment.embedding.version_upgrade_option == "NoAutoUpgrade" &&
      azurerm_cognitive_deployment.chat.sku[0].capacity == 10 &&
    azurerm_cognitive_deployment.embedding.sku[0].capacity == 10)
    error_message = "the deployments must be of the models given, in versions that stay"
  }

  assert {
    condition = (azurerm_search_service.this.sku == "basic" && azurerm_search_service.this.replica_count == 1 &&
    azurerm_cognitive_account.this.sku_name == "S0")
    error_message = "small must be the smallest that takes a private endpoint"
  }

  assert {
    condition = { for k, a in azurerm_role_assignment.app : k => [a.scope, a.role_definition_name, a.principal_id, a.principal_type] } == {
      openai    = [azurerm_cognitive_account.this.id, "Cognitive Services OpenAI User", "88888888-8888-8888-8888-888888888888", "ServicePrincipal"]
      search    = [azurerm_search_service.this.id, "Search Index Data Contributor", "88888888-8888-8888-8888-888888888888", "ServicePrincipal"]
      index     = [azurerm_search_service.this.id, "factory-search-index-acme-orders-dev", "88888888-8888-8888-8888-888888888888", "ServicePrincipal"]
      documents = [azurerm_storage_container.documents.id, "Storage Blob Data Reader", "88888888-8888-8888-8888-888888888888", "ServicePrincipal"]
    }
    error_message = "the app has exactly four roles, each on this item's own resource"
  }

  assert {
    condition     = jsonencode(module.identity.grants) == "{}"
    error_message = "without a registry the app's identity is given no role by the identity's module"
  }

  assert {
    condition     = length(azurerm_role_assignment.ingest) == 0 && length(time_sleep.pull_right) == 0
    error_message = "by default nobody loads documents, and nothing waits"
  }

  assert {
    condition = tomap(local.environment) == tomap({
      AZURE_CLIENT_ID       = "77777777-7777-7777-7777-777777777777"
      AZURE_OPENAI_ENDPOINT = "https://mock.openai.azure.com/"
      DOCUMENTS_STORAGE     = "https://mockaccount.blob.core.windows.net/documents"
      EMBEDDING_MODEL       = "text-embedding-3-large"
      MODEL                 = "example-model"
      SEARCH_ENDPOINT       = "https://mock.search.windows.net"
    })
    error_message = "the app must be told where everything is"
  }

  assert {
    condition = (output.url == "https://api.mock-00000000.eastus.azurecontainerapps.io" &&
      output.documents_storage == "https://mockaccount.blob.core.windows.net/documents" &&
    output.service_identity == "88888888-8888-8888-8888-888888888888")
    error_message = "the outputs must be those of the app, the documents and the identity"
  }

  assert {
    condition = (azurerm_resource_group.this.name == "acme-orders-dev-docs" &&
      azurerm_resource_group.this.tags == tomap({ app = "orders" }) && azurerm_cognitive_account.this.tags == tomap({ app = "orders" }) &&
      azurerm_search_service.this.tags == tomap({ app = "orders" }) && azurerm_cognitive_account.this.location == "eastus" &&
    azurerm_search_service.this.location == "eastus")
    error_message = "everything must be in the region, with the tags"
  }

  assert {
    condition = (azurerm_cognitive_account.this.name == "acme-orders-dev-docs-${substr(sha256("33333333-3333-3333-3333-333333333333"), 0, 6)}" &&
      azurerm_cognitive_account.this.custom_subdomain_name == azurerm_cognitive_account.this.name &&
    azurerm_search_service.this.name == azurerm_cognitive_account.this.name)
    error_message = "names unique in all of Azure carry a hash of the subscription"
  }
}

# Every setting with a value that is no default. What reaches the modules is for tests/wiring.yaml.
run "wiring" {
  state_key = "wiring" # another name: the guard would refuse it over the first run's

  variables {
    name              = "one"
    image             = "acmeorders.azurecr.io/docs:2"
    registry          = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/images/providers/Microsoft.ContainerRegistry/registries/acmeOrders"
    port              = 3000
    health_path       = "/up"
    size              = "large"
    subnet            = "data"
    model             = "other.model"
    model_version     = "2"
    embedding_model   = "other-embedding"
    variables         = { LOG_LEVEL = "info" }
    ingest_identities = ["11111111-aaaa-bbbb-cccc-111111111111", "11111111-aaaa-bbbb-cccc-111111111111"]
    private_dns_zones = {
      "privatelink.openai.azure.com"      = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns/providers/Microsoft.Network/privateDnsZones/privatelink.openai.azure.com"
      "privatelink.search.windows.net"    = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns/providers/Microsoft.Network/privateDnsZones/privatelink.search.windows.net"
      "privatelink.blob.core.windows.net" = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"
    }
  }

  assert {
    condition     = local.subnet_id == "${var.context.network.id}/subnets/data" && local.app_subnet_id == "${var.context.network.id}/subnets/containers"
    error_message = "each subnet must be the one named"
  }

  assert {
    condition = (azurerm_resource_group.this.name == "acme-orders-dev-one" &&
    startswith(azurerm_cognitive_account.this.name, "acme-orders-dev-one-") && startswith(azurerm_search_service.this.name, "acme-orders-dev-one-"))
    error_message = "name must keep two uses apart"
  }

  assert {
    condition = jsonencode(terraform_data.documents.triggers_replace) == jsonencode({
      resource_group_name  = "acme-orders-dev-one"
      location             = "eastus"
      storage_account_name = module.documents.name
      container_name       = "documents"
    })
    error_message = "a change that would replace the documents' account or container replaces the guard, which refuses"
  }

  assert {
    condition = (azurerm_cognitive_deployment.chat.name == "other.model" && azurerm_cognitive_deployment.chat.model[0].version == "2" &&
      azurerm_cognitive_deployment.embedding.name == "other-embedding" && local.environment.MODEL == "other.model" &&
    local.environment.EMBEDDING_MODEL == "other-embedding" && local.environment.LOG_LEVEL == "info")
    error_message = "the models given must be deployed and named to the app"
  }

  assert {
    condition = (azurerm_cognitive_deployment.chat.sku[0].capacity == 100 && azurerm_cognitive_deployment.embedding.sku[0].capacity == 100 &&
    azurerm_search_service.this.sku == "standard" && azurerm_search_service.this.replica_count == 2)
    error_message = "size must set the quota and the search service"
  }

  assert {
    condition = { for k, a in azurerm_role_assignment.ingest : k => [a.scope, a.role_definition_name, a.principal_id, a.principal_type] } == {
      "11111111-aaaa-bbbb-cccc-111111111111" = [azurerm_storage_container.documents.id, "Storage Blob Data Contributor", "11111111-aaaa-bbbb-cccc-111111111111", "ServicePrincipal"]
    }
    error_message = "an ingest identity writes the documents container only, and must be no person"
  }

  assert {
    condition = (length(time_sleep.pull_right) == 1 && time_sleep.pull_right[0].create_duration == "2m" &&
    time_sleep.pull_right[0].triggers == tomap({ scope = var.registry, principal_id = "88888888-8888-8888-8888-888888888888" }))
    error_message = "a new grant of AcrPull takes minutes to work"
  }

  assert {
    condition     = jsonencode(module.identity.grants) == jsonencode({ registry = { scope = var.registry, role = "AcrPull" } })
    error_message = "the identity's module must give AcrPull on the registry and nothing else"
  }
}

run "medium" {
  command = plan

  variables {
    size = "medium"
  }

  assert {
    condition = (azurerm_cognitive_deployment.chat.sku[0].capacity == 50 && azurerm_cognitive_deployment.embedding.sku[0].capacity == 50 &&
    azurerm_search_service.this.sku == "standard" && azurerm_search_service.this.replica_count == 1)
    error_message = "medium is a standard search service with one replica"
  }

  assert {
    condition     = local.subnet_id == "${var.context.network.id}/subnets/apps"
    error_message = "by default the private addresses are in the network's first subnet"
  }
}

# The deploy identity can grant nothing there.
run "registry_elsewhere" {
  variables {
    image    = "acmeimages-a1b2c3.azurecr.io/docs:2"
    registry = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/images/providers/Microsoft.ContainerRegistry/registries/acmeimages"
  }

  assert {
    condition     = local.registry_is_in == false && length(time_sleep.pull_right) == 0
    error_message = "the registry's owner grants the role on a registry in another subscription"
  }

  assert {
    condition     = jsonencode(module.identity.grants) == "{}"
    error_message = "there the app's identity is given no role by this item"
  }
}

# A long pattern, with what a search service's name may not hold, and Azure's IDs in either case.
run "long_name" {
  command   = plan
  state_key = "long_name"

  variables {
    name = "a--very-long-name-22"
    context = {
      boundary = { cloud = "azure", id = "acme-orders-prod", cloud_id = "AbCdEf00-3333-3333-3333-333333333333", app = "orders", env = "dev", region = "westeurope" }
      naming   = { pattern = "Acme-Orders-And-Fulfilment-Platform--Wholesale-{resource}" }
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
  }

  assert {
    condition = (length(azurerm_cognitive_account.this.name) <= 64 && length(azurerm_search_service.this.name) <= 60 &&
      can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", azurerm_search_service.this.name)) &&
      can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", azurerm_cognitive_account.this.name)) &&
    endswith(azurerm_search_service.this.name, substr(sha256("abcdef00-3333-3333-3333-333333333333"), 0, 6)))
    error_message = "names must fit, hold no capitals or double hyphens, and keep the hash of the lower-case subscription"
  }

  assert {
    condition     = (length("${module.resource_name.value}-openai") <= 80 && length("${module.resource_name.value}-search") <= 80)
    error_message = "an endpoint's name must fit"
  }

  assert {
    condition     = azurerm_role_assignment.app["index"].role_definition_name == "factory-search-index-acme-orders-prod"
    error_message = "the index role must be the one this boundary made"
  }

  assert {
    condition = (terraform_data.documents.triggers_replace.location == "westeurope" &&
      terraform_data.documents.triggers_replace.resource_group_name == azurerm_resource_group.this.name &&
    terraform_data.documents.triggers_replace.storage_account_name == module.documents.name)
    error_message = "the guard must follow the region and the names"
  }
}

run "same_model" {
  command = plan

  variables {
    embedding_model = "example-model"
  }

  expect_failures = [azurerm_resource_group.this]
}

run "reserved" {
  command = plan

  variables {
    variables = { SEARCH_ENDPOINT = "x" }
  }

  expect_failures = [var.variables]
}

run "reserved_here" {
  command = plan

  variables {
    variables = { AZURE_OPENAI_ENDPOINT = "x" }
  }

  expect_failures = [azurerm_resource_group.this]
}

run "a_person" {
  command = plan

  variables {
    ingest_identities = ["app@acme.com"]
  }

  expect_failures = [var.ingest_identities]
}

run "image_elsewhere" {
  command = plan

  variables {
    image    = "acmeimages.example.com/docs:2"
    registry = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/images/providers/Microsoft.ContainerRegistry/registries/acmeimages"
  }

  expect_failures = [azurerm_resource_group.this]
}

run "unknown_subnet" {
  command = plan

  variables {
    subnet = "elsewhere"
  }

  expect_failures = [var.subnet]
}

run "same_subnet_by_default" {
  command = plan

  variables {
    app_subnet = "apps"
  }

  expect_failures = [var.subnet]
}
