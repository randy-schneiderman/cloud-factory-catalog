locals {
  # The validation of subnet makes sure that it exists.
  subnets   = { for id in var.context.network.subnets : split("/", id)[10] => id }
  subnet_id = var.subnet == null ? var.context.network.subnets[0] : local.subnets[var.subnet]

  # Unique in all of Azure, as the storage account's name is.
  workspace_name = "${module.workspace_name.value}${substr(sha256(lower(var.context.boundary.cloud_id)), 0, 6)}"

  # What Azure can only change by making the workspace anew. The guard below watches the same.
  workspace = {
    name = local.workspace_name
    # The group's name keeps the hyphens that the other names drop, so it can change on its own.
    resource_group_name = module.group_name.value
    location            = var.context.boundary.region
    # From the name, so that planning calls nothing on the storage's data address.
    storage_data_lake_gen2_filesystem_id = "https://${module.store.name}.dfs.core.windows.net/workspace"
    managed_resource_group_name          = "${local.workspace_name}-managed"
    managed_virtual_network_enabled      = true
    data_exfiltration_protection_enabled = true
    compute_subnet_id                    = null
  }

  # Writers must be service principals, which Azure checks when told so: no person gets write access.
  # A reader may be a group, so Azure is left to look the type up. toset: an entry may be repeated.
  grants = merge(
    { for id in toset(var.ingest_identities) : "ingest ${id}" => {
    container = "landing", role = "Storage Blob Data Contributor", principal = id, type = "ServicePrincipal" } },
    { for id in toset(var.transform_identities) : "transform landing ${id}" => {
    container = "landing", role = "Storage Blob Data Reader", principal = id, type = "ServicePrincipal" } },
    { for id in toset(var.transform_identities) : "transform curated ${id}" => {
    container = "curated", role = "Storage Blob Data Contributor", principal = id, type = "ServicePrincipal" } },
    { for id in setsubtract(var.reader_identities, compact([var.sql_admin])) : "reader ${id}" => {
    container = "curated", role = "Storage Blob Data Reader", principal = id, type = null } },
  )
}

data "azurerm_client_config" "current" {}

module "group_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 90
}

module "workspace_name" {
  source = "../../modules/names"

  pattern    = lower(var.context.naming.pattern)
  name       = var.name
  max_length = 40
  compact    = true
}

# The private endpoints' names, which get "-blob" and the like.
module "resource_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 75
}

resource "azurerm_resource_group" "this" {
  name     = module.group_name.value
  location = var.context.boundary.region
  tags     = var.context.tags
}

# The account, and the container the workspace keeps its own files in. The data's containers are
# below, made last, so that a removal stops at them.
module "store" {
  source = "../../modules/object-store"

  context            = var.context
  resource_group     = azurerm_resource_group.this.name
  name               = var.name
  containers         = ["workspace"]
  data_lake          = true
  archive_after_days = var.archive_after_days
  archive_containers = ["landing"]
  public_access      = false
}

module "blob_endpoint" {
  source = "../../modules/private-endpoint"

  context           = var.context
  resource_group    = azurerm_resource_group.this.name
  name              = "${module.resource_name.value}-blob"
  target_id         = module.store.id
  subresource       = "blob"
  zone              = "privatelink.blob.core.windows.net"
  subnet_id         = local.subnet_id
  private_dns_zones = var.private_dns_zones
}

module "dfs_endpoint" {
  source = "../../modules/private-endpoint"

  context           = var.context
  resource_group    = azurerm_resource_group.this.name
  name              = "${module.resource_name.value}-dfs"
  target_id         = module.store.id
  subresource       = "dfs"
  zone              = "privatelink.dfs.core.windows.net"
  subnet_id         = local.subnet_id
  private_dns_zones = var.private_dns_zones
}

# Serverless SQL only: no dedicated pool is ever made. Only Entra ID signs in, and no password is set.
resource "azurerm_synapse_workspace" "this" {
  name                = local.workspace.name
  resource_group_name = local.workspace.resource_group_name
  location            = local.workspace.location
  tags                = var.context.tags

  storage_data_lake_gen2_filesystem_id = local.workspace.storage_data_lake_gen2_filesystem_id
  managed_resource_group_name          = local.workspace.managed_resource_group_name

  compute_subnet_id                    = local.workspace.compute_subnet_id
  managed_virtual_network_enabled      = local.workspace.managed_virtual_network_enabled
  data_exfiltration_protection_enabled = local.workspace.data_exfiltration_protection_enabled
  azuread_authentication_only          = true
  public_network_access_enabled        = false

  identity {
    type = "SystemAssigned"
  }

  # No prevent_destroy here: a workspace that Azure failed to make is tainted, and must be made
  # again. terraform_data.workspace refuses the changes that would replace a good one.
  lifecycle {
    # None is asked for, so Azure gives a name of its own, which would otherwise replace the workspace.
    ignore_changes = [sql_administrator_login]

    precondition {
      condition     = !startswith(local.workspace_name, "factory")
      error_message = "name must not start with factory."
    }
  }

  # It is in the group, and its container is in the store.
  depends_on = [azurerm_resource_group.this, module.store]
}

# Refuses a change that would replace the workspace, with the SQL objects the team made in it. It is
# made after the workspace, so a first run that fails leaves those settings free to change.
resource "terraform_data" "workspace" {
  triggers_replace = local.workspace

  lifecycle {
    prevent_destroy = true
  }

  depends_on = [azurerm_synapse_workspace.this]
}

module "sql_endpoint" {
  source = "../../modules/private-endpoint"

  context           = var.context
  resource_group    = azurerm_resource_group.this.name
  name              = "${module.resource_name.value}-sql"
  target_id         = azurerm_synapse_workspace.this.id
  subresource       = "SqlOnDemand"
  zone              = "privatelink.sql.azuresynapse.net"
  subnet_id         = local.subnet_id
  private_dns_zones = var.private_dns_zones
}

# Serverless SQL is not in a network of the company, so it cannot use the private endpoints. This lets
# this one workspace, and nothing else, reach the storage, which stays closed to the public.
resource "azurerm_storage_account_network_rules" "this" {
  storage_account_id = module.store.id
  default_action     = "Deny"
  bypass             = ["None"]

  private_link_access {
    endpoint_resource_id = azurerm_synapse_workspace.this.id
  }
}

# Azure makes this grant only for a service principal, a managed identity included. The
# administrators wait for it, so that a person or a group is never made one.
resource "azurerm_role_assignment" "sql_admin" {
  count = var.sql_admin == null ? 0 : 1

  scope                = azurerm_storage_container.data["curated"].id
  role_definition_name = "Storage Blob Data Reader"
  principal_id         = var.sql_admin
  principal_type       = "ServicePrincipal"

  lifecycle {
    # As for the identities below: the deploy identity cannot grant itself a role.
    precondition {
      condition     = lower(var.sql_admin) != lower(data.azurerm_client_config.current.object_id)
      error_message = "sql_admin must not name the identity that runs this, which is the deploy identity."
    }
  }
}

# Azure has two administrator settings, and which of them serverless SQL goes by is not proven: the
# same identity is set in both.
resource "azurerm_synapse_workspace_sql_aad_admin" "this" {
  count = var.sql_admin == null ? 0 : 1

  synapse_workspace_id = azurerm_synapse_workspace.this.id
  login                = "sql-admin"
  object_id            = var.sql_admin
  tenant_id            = data.azurerm_client_config.current.tenant_id

  depends_on = [azurerm_role_assignment.sql_admin]
}

resource "azurerm_synapse_workspace_aad_admin" "this" {
  count = var.sql_admin == null ? 0 : 1

  synapse_workspace_id = azurerm_synapse_workspace.this.id
  login                = "sql-admin"
  object_id            = var.sql_admin
  tenant_id            = data.azurerm_client_config.current.tenant_id

  depends_on = [azurerm_role_assignment.sql_admin]
}

# Made after everything that stays on a removal. The account's policy refuses to delete a container, so
# a run that takes the item out stops here and keeps what these depend on, the workspace and its SQL
# objects included.
resource "azurerm_storage_container" "data" {
  for_each = toset(["landing", "curated"])

  name                  = each.key
  storage_account_id    = module.store.id
  container_access_type = "private"

  depends_on = [
    module.store,
    module.blob_endpoint,
    module.dfs_endpoint,
    module.sql_endpoint,
    azurerm_storage_account_network_rules.this,
    terraform_data.workspace,
  ]
}

resource "azurerm_role_assignment" "identities" {
  for_each = local.grants

  scope                = azurerm_storage_container.data[each.value.container].id
  role_definition_name = each.value.role
  principal_id         = each.value.principal
  principal_type       = each.value.type

  lifecycle {
    # The run signs in as the deploy identity, whose code comes from the team's repository. It cannot grant
    # itself a role, so without this a run would fail halfway.
    precondition {
      condition     = lower(each.value.principal) != lower(data.azurerm_client_config.current.object_id)
      error_message = "ingest_identities, transform_identities and reader_identities must not name the identity that runs this, which is the deploy identity. Name the identity of your app."
    }
  }
}

# What the workspace reads for SQL logins that are let use its identity: it reads the data, and writes
# only its own container. So an SQL administrator cannot write data through it.
resource "azurerm_role_assignment" "workspace" {
  for_each = {
    landing   = { scope = azurerm_storage_container.data["landing"].id, role = "Storage Blob Data Reader" }
    curated   = { scope = azurerm_storage_container.data["curated"].id, role = "Storage Blob Data Reader" }
    workspace = { scope = "${module.store.id}/blobServices/default/containers/workspace", role = "Storage Blob Data Contributor" }
  }

  scope                = each.value.scope
  role_definition_name = each.value.role
  principal_id         = azurerm_synapse_workspace.this.identity[0].principal_id
  principal_type       = "ServicePrincipal"
}
