locals {
  # The validations of app_subnet and subnet make sure that both exist and differ.
  subnets       = { for id in var.context.network.subnets : split("/", id)[10] => id }
  app_subnet_id = local.subnets[var.app_subnet]
  subnet_id     = var.subnet == null ? var.context.network.subnets[0] : local.subnets[var.subnet]

  # A registry's resource ID holds its subscription and its name. The host name is taken from the image,
  # since Azure can add a hash to it.
  image_host     = split("/", var.image)[0]
  registry_name  = var.registry == null ? "" : lower(split("/", var.registry)[8])
  registry_is_in = var.registry == null ? false : lower(split("/", var.registry)[2]) == lower(var.context.boundary.cloud_id)

  # The names of the OpenAI account and the search service are unique in all of Azure.
  name_hash   = substr(sha256(lower(var.context.boundary.cloud_id)), 0, 6)
  openai_name = "${module.openai_name.value}-${local.name_hash}"
  search_name = "${module.search_name.value}-${local.name_hash}"

  # quota: thousands of tokens a minute, for each of the two deployments.
  sizes = {
    small  = { quota = 10, search_sku = "basic", search_replicas = 1 }
    medium = { quota = 50, search_sku = "standard", search_replicas = 1 }
    large  = { quota = 100, search_sku = "standard", search_replicas = 2 }
  }
  size = local.sizes[var.size]

  environment = merge(var.variables, {
    # Azure's client libraries read this one. Without it they do not know which identity to use.
    AZURE_CLIENT_ID       = module.identity.client_id
    AZURE_OPENAI_ENDPOINT = azurerm_cognitive_account.this.endpoint
    DOCUMENTS_STORAGE     = local.documents_url
    EMBEDDING_MODEL       = azurerm_cognitive_deployment.embedding.name
    MODEL                 = azurerm_cognitive_deployment.chat.name
    SEARCH_ENDPOINT       = azurerm_search_service.this.endpoint
  })

  documents_url = "${module.documents.blob_endpoint}${azurerm_storage_container.documents.name}"
}

data "azurerm_client_config" "current" {}

module "group_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 90
}

# The app's identity, and the private endpoints, which get "-openai" and the like.
module "resource_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 70
}

# Each is followed by a hyphen and the six characters of name_hash. A search service's name may hold
# no capitals and no two hyphens in a row.
module "openai_name" {
  source = "../../modules/names"

  pattern    = replace(lower(var.context.naming.pattern), "/[^a-z0-9{}]+/", "-")
  name       = replace(var.name, "/-+/", "-")
  max_length = 57
}

module "search_name" {
  source = "../../modules/names"

  pattern    = replace(lower(var.context.naming.pattern), "/[^a-z0-9{}]+/", "-")
  name       = replace(var.name, "/-+/", "-")
  max_length = 53
}

resource "azurerm_resource_group" "this" {
  name     = module.group_name.value
  location = var.context.boundary.region
  tags     = var.context.tags

  lifecycle {
    # Not validations: item.yaml has the same rules for variables on every cloud, and no rule across
    # settings.
    precondition {
      condition     = length(setintersection(keys(var.variables), ["AZURE_CLIENT_ID", "AZURE_OPENAI_ENDPOINT", "EMBEDDING_MODEL"])) == 0
      error_message = "variables may not hold AZURE_CLIENT_ID, AZURE_OPENAI_ENDPOINT or EMBEDDING_MODEL: this item sets them."
    }

    # Each deployment has the name of its model.
    precondition {
      condition     = lower(var.model) != lower(var.embedding_model)
      error_message = "embedding_model must not be the same as model."
    }

    # Otherwise the app would send a token of its identity to a host that is not the registry.
    precondition {
      condition     = var.registry == null || can(regex("^${local.registry_name}(-[a-z0-9]+)?[.]azurecr[.]io/.", var.image))
      error_message = "image must be in the registry given: with registry, it starts with ${local.registry_name}.azurecr.io/, or with the longer name Azure shows as the registry's login server."
    }
  }
}

# A name that starts with factory is refused by the identity's module, which gets the same start.
# Removing it purges it, by the provider's default, so the name is free again at once.
resource "azurerm_cognitive_account" "this" {
  name                = local.openai_name
  resource_group_name = azurerm_resource_group.this.name
  location            = var.context.boundary.region
  tags                = var.context.tags
  kind                = "OpenAI"
  sku_name            = "S0"

  # Entra ID tokens need a host name of the account's own.
  custom_subdomain_name = local.openai_name

  local_auth_enabled            = false
  public_network_access_enabled = false
}

# Standard keeps the processing in the region. A version that upgraded by itself would be put back by
# the next run. A new model is deployed, and the app moved to it, before the old one is removed: if the
# region does not offer it or there is no quota, the old one goes on serving.
resource "azurerm_cognitive_deployment" "chat" {
  name                   = var.model
  cognitive_account_id   = azurerm_cognitive_account.this.id
  version_upgrade_option = "NoAutoUpgrade"

  model {
    format  = "OpenAI"
    name    = var.model
    version = var.model_version
  }

  sku {
    name     = "Standard"
    capacity = local.size.quota
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "azurerm_cognitive_deployment" "embedding" {
  name                   = var.embedding_model
  cognitive_account_id   = azurerm_cognitive_account.this.id
  version_upgrade_option = "NoAutoUpgrade"

  model {
    format  = "OpenAI"
    name    = var.embedding_model
    version = "1"
  }

  sku {
    name     = "Standard"
    capacity = local.size.quota
  }

  lifecycle {
    create_before_destroy = true
  }

  # Azure takes one change of an account at a time.
  depends_on = [azurerm_cognitive_deployment.chat]
}

# The index in it is made from the documents, so nothing here protects it.
resource "azurerm_search_service" "this" {
  name                = local.search_name
  resource_group_name = azurerm_resource_group.this.name
  location            = var.context.boundary.region
  tags                = var.context.tags
  sku                 = local.size.search_sku
  replica_count       = local.size.search_replicas

  # Sign-in with Entra ID only, and no way in but the private endpoint.
  local_authentication_enabled  = false
  public_network_access_enabled = false
  network_rule_bypass_option    = "None"
}

# The account only: the documents' container is below, made last.
module "documents" {
  source = "../../modules/object-store"

  context        = var.context
  resource_group = azurerm_resource_group.this.name
  name           = var.name
  containers     = []
  public_access  = false
}

# The account has public access off. This also shuts out Azure's trusted services, which nothing here
# needs.
resource "azurerm_storage_account_network_rules" "this" {
  storage_account_id = module.documents.id
  default_action     = "Deny"
  bypass             = ["None"]
}

module "openai_endpoint" {
  source = "../../modules/private-endpoint"

  context           = var.context
  resource_group    = azurerm_resource_group.this.name
  name              = "${module.resource_name.value}-openai"
  target_id         = azurerm_cognitive_account.this.id
  subresource       = "account"
  zone              = "privatelink.openai.azure.com"
  subnet_id         = local.subnet_id
  private_dns_zones = var.private_dns_zones

  # Azure takes one change of an account at a time.
  depends_on = [azurerm_cognitive_deployment.embedding]
}

module "search_endpoint" {
  source = "../../modules/private-endpoint"

  context           = var.context
  resource_group    = azurerm_resource_group.this.name
  name              = "${module.resource_name.value}-search"
  target_id         = azurerm_search_service.this.id
  subresource       = "searchService"
  zone              = "privatelink.search.windows.net"
  subnet_id         = local.subnet_id
  private_dns_zones = var.private_dns_zones
}

module "blob_endpoint" {
  source = "../../modules/private-endpoint"

  context           = var.context
  resource_group    = azurerm_resource_group.this.name
  name              = "${module.resource_name.value}-blob"
  target_id         = module.documents.id
  subresource       = "blob"
  zone              = "privatelink.blob.core.windows.net"
  subnet_id         = local.subnet_id
  private_dns_zones = var.private_dns_zones
}

# The app's own identity. The deploy identity can grant nothing outside the boundary's subscription:
# for a registry there, its owner does.
module "identity" {
  source = "../../modules/workload-identity"

  context        = var.context
  resource_group = azurerm_resource_group.this.name
  name           = module.resource_name.value
  grants         = local.registry_is_in ? { registry = { scope = var.registry, role = "AcrPull" } } : {}
}

# Made after what stays on a removal. The account's policy refuses to delete a container, so a run that
# takes the item out stops here and keeps the documents, the app's identity and its right to pull.
resource "azurerm_storage_container" "documents" {
  name                  = "documents"
  storage_account_id    = module.documents.id
  container_access_type = "private"

  depends_on = [
    azurerm_resource_group.this,
    module.documents,
    module.blob_endpoint,
    module.identity,
    azurerm_storage_account_network_rules.this,
  ]
}

# Refuses a change that would replace the documents' account or container: a new name or region would
# otherwise delete all that can be deleted before Azure's policy stops at the container. It is made after
# the container, so a first run that fails leaves those settings free to change. When the item is taken
# out, Terraform no longer sees prevent_destroy and the removal goes on as before.
resource "terraform_data" "documents" {
  triggers_replace = {
    resource_group_name  = module.group_name.value
    location             = var.context.boundary.region
    storage_account_name = module.documents.name
    container_name       = azurerm_storage_container.documents.name
  }

  lifecycle {
    prevent_destroy = true
  }

  depends_on = [azurerm_storage_container.documents]
}

# All the app may do, each on this item's own resource. It reads documents and never changes them.
# The index role is boundary's own: it makes and removes indexes, and leaves the service as it is.
resource "azurerm_role_assignment" "app" {
  for_each = {
    openai    = { scope = azurerm_cognitive_account.this.id, role = "Cognitive Services OpenAI User" }
    search    = { scope = azurerm_search_service.this.id, role = "Search Index Data Contributor" }
    index     = { scope = azurerm_search_service.this.id, role = "factory-search-index-${var.context.boundary.id}" }
    documents = { scope = azurerm_storage_container.documents.id, role = "Storage Blob Data Reader" }
  }

  scope                = each.value.scope
  role_definition_name = each.value.role
  principal_id         = module.identity.principal_id
  principal_type       = "ServicePrincipal"
}

# Services only, which Azure checks when told so: no person gets write access.
resource "azurerm_role_assignment" "ingest" {
  for_each = toset(var.ingest_identities)

  scope                = azurerm_storage_container.documents.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = each.value
  principal_type       = "ServicePrincipal"

  lifecycle {
    # The run signs in as the deploy identity, whose code comes from the team's repository. It cannot grant
    # itself a role, so without this a run would fail halfway.
    precondition {
      condition     = lower(each.value) != lower(data.azurerm_client_config.current.object_id)
      error_message = "ingest_identities must not name the identity that runs this, which is the deploy identity: it has every right on the documents already. Name the identity of what loads them."
    }
  }
}

# A new grant of AcrPull takes minutes to work, and an app that fails to pull its image is not made.
resource "time_sleep" "pull_right" {
  count = local.registry_is_in ? 1 : 0

  create_duration = "2m"

  # What makes the grant anew makes the wait anew.
  triggers = {
    scope        = var.registry
    principal_id = module.identity.principal_id
  }

  depends_on = [module.identity]
}

module "service" {
  source = "../../modules/container-service"

  context         = var.context
  resource_group  = azurerm_resource_group.this.name
  name            = var.name
  image           = var.image
  registry_server = var.registry == null ? null : local.image_host
  port            = var.port
  health_path     = var.health_path
  size            = var.size
  variables       = local.environment
  identity_id     = module.identity.id
  app_subnet_id   = local.app_subnet_id
  network_id      = var.context.network.id

  # The app starts once it can pull its image, sign in and reach everything.
  depends_on = [
    module.identity,
    time_sleep.pull_right,
    azurerm_role_assignment.app,
    module.openai_endpoint,
    module.search_endpoint,
    module.blob_endpoint,
  ]
}
