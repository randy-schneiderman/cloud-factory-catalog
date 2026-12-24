# What the storage account and the endpoints look like is tested in their modules; what they are
# handed is in wiring.yaml. Here: what this item makes itself.

mock_provider "azurerm" {
  source = "../../mocks"
}

# The mock gives every resource of a type one ID: the containers need their own.
override_resource {
  target = azurerm_storage_container.data["landing"]
  values = {
    id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.Storage/storageAccounts/mockaccount/blobServices/default/containers/landing"
  }
}

override_resource {
  target = azurerm_storage_container.data["curated"]
  values = {
    id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.Storage/storageAccounts/mockaccount/blobServices/default/containers/curated"
  }
}

variables {
  context = {
    boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "33333333-3333-3333-3333-333333333333", app = "orders", env = "dev", region = "eastus" }
    naming   = { pattern = "acme-orders-dev-{resource}" }
    tags     = { app = "orders" }
    network = {
      id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev"
      subnets = [
        "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/apps",
        "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/data",
      ]
    }
    guardrails = { public_ip = { value = "denied", enforced_by = "cloud" } }
  }
}

run "private_and_passwordless" {
  assert {
    condition     = azurerm_synapse_workspace.this.azuread_authentication_only == true && azurerm_synapse_workspace.this.sql_administrator_login == null && azurerm_synapse_workspace.this.sql_administrator_login_password == null
    error_message = "only Entra ID signs in, and no SQL administrator name or password is set"
  }

  assert {
    condition     = azurerm_synapse_workspace.this.managed_virtual_network_enabled == true && azurerm_synapse_workspace.this.data_exfiltration_protection_enabled == true
    error_message = "the workspace has its own virtual network and cannot send data elsewhere"
  }

  assert {
    condition     = azurerm_synapse_workspace.this.public_network_access_enabled == false
    error_message = "the workspace has no public access"
  }

  assert {
    condition     = azurerm_synapse_workspace.this.identity[0].type == "SystemAssigned"
    error_message = "the workspace has an identity of its own"
  }

  assert {
    condition     = azurerm_synapse_workspace.this.name == "acmeordersdevdata16fea1" && azurerm_synapse_workspace.this.managed_resource_group_name == "acmeordersdevdata16fea1-managed"
    error_message = "the workspace's name is the pattern's, with a hash of the subscription"
  }

  assert {
    condition     = azurerm_synapse_workspace.this.storage_data_lake_gen2_filesystem_id == "https://${module.store.name}.dfs.core.windows.net/workspace"
    error_message = "the workspace keeps its own files apart from the data"
  }

  # Everything that Azure can only change by making the workspace anew, so that the guard sees it.
  # The group's name keeps the hyphens that the workspace's drops.
  assert {
    condition = jsonencode(terraform_data.workspace.triggers_replace) == jsonencode({
      name                                 = azurerm_synapse_workspace.this.name
      resource_group_name                  = azurerm_synapse_workspace.this.resource_group_name
      location                             = azurerm_synapse_workspace.this.location
      storage_data_lake_gen2_filesystem_id = azurerm_synapse_workspace.this.storage_data_lake_gen2_filesystem_id
      managed_resource_group_name          = azurerm_synapse_workspace.this.managed_resource_group_name
      managed_virtual_network_enabled      = azurerm_synapse_workspace.this.managed_virtual_network_enabled
      data_exfiltration_protection_enabled = azurerm_synapse_workspace.this.data_exfiltration_protection_enabled
      compute_subnet_id                    = azurerm_synapse_workspace.this.compute_subnet_id
    })
    error_message = "a change that would replace the workspace replaces the guard, which refuses"
  }

  assert {
    condition     = azurerm_synapse_workspace.this.resource_group_name == azurerm_resource_group.this.name
    error_message = "the workspace is in the item's group"
  }

  assert {
    condition     = azurerm_synapse_workspace.this.location == "eastus" && azurerm_synapse_workspace.this.tags == tomap({ app = "orders" }) && azurerm_resource_group.this.location == "eastus" && azurerm_resource_group.this.tags == tomap({ app = "orders" })
    error_message = "everything is in the boundary's region with its tags"
  }

  assert {
    condition     = length(azurerm_storage_account_network_rules.this.private_link_access) == 1 && azurerm_storage_account_network_rules.this.default_action == "Deny" && toset(azurerm_storage_account_network_rules.this.bypass) == toset(["None"])
    error_message = "the storage lets in no network and no service but the one named"
  }

  assert {
    condition     = one(azurerm_storage_account_network_rules.this.private_link_access).endpoint_resource_id == azurerm_synapse_workspace.this.id
    error_message = "the one service let in is this workspace"
  }

  assert {
    condition     = toset(keys(azurerm_storage_container.data)) == toset(["landing", "curated"]) && alltrue([for name, c in azurerm_storage_container.data : c.name == name && c.container_access_type == "private"])
    error_message = "landing and curated, both private"
  }

  assert {
    condition     = length(azurerm_synapse_workspace_sql_aad_admin.this) == 0 && length(azurerm_synapse_workspace_aad_admin.this) == 0 && length(azurerm_role_assignment.sql_admin) == 0
    error_message = "without sql_admin no administrator is set"
  }

  assert {
    condition     = length(azurerm_role_assignment.identities) == 0
    error_message = "nobody is named, so nobody gets access"
  }

  assert {
    condition = {
      for key, grant in azurerm_role_assignment.workspace : key => "${grant.role_definition_name} ${grant.scope} ${grant.principal_id} ${grant.principal_type}"
      } == {
      landing   = "Storage Blob Data Reader ${azurerm_storage_container.data["landing"].id} 12121212-1212-1212-1212-121212121212 ServicePrincipal"
      curated   = "Storage Blob Data Reader ${azurerm_storage_container.data["curated"].id} 12121212-1212-1212-1212-121212121212 ServicePrincipal"
      workspace = "Storage Blob Data Contributor ${module.store.id}/blobServices/default/containers/workspace 12121212-1212-1212-1212-121212121212 ServicePrincipal"
    }
    error_message = "the workspace reads the data and writes only its own files, on this storage"
  }

  assert {
    condition     = output.landing_storage == "https://${module.store.name}.dfs.core.windows.net/landing" && output.curated_storage == "https://${module.store.name}.dfs.core.windows.net/curated" && output.warehouse == "mockworkspace-ondemand.sql.azuresynapse.net"
    error_message = "the outputs are the two containers' addresses and the serverless endpoint"
  }
}

# The same identity twice in a list, and in several lists.
run "named" {
  variables {
    ingest_identities    = ["11111111-aaaa-bbbb-cccc-111111111111", "11111111-aaaa-bbbb-cccc-111111111111"]
    transform_identities = ["22222222-aaaa-bbbb-cccc-222222222222", "11111111-aaaa-bbbb-cccc-111111111111"]
    reader_identities    = ["33333333-aaaa-bbbb-cccc-333333333333", "22222222-aaaa-bbbb-cccc-222222222222"]
    sql_admin            = "44444444-aaaa-bbbb-cccc-444444444444"
  }

  assert {
    condition = sort([
      for grant in azurerm_role_assignment.identities : "${substr(grant.principal_id, 0, 8)} ${grant.role_definition_name} ${basename(grant.scope)} ${grant.principal_type == "ServicePrincipal" ? "ServicePrincipal" : "looked up"}"
      ]) == sort([
      "11111111 Storage Blob Data Contributor landing ServicePrincipal",
      "11111111 Storage Blob Data Reader landing ServicePrincipal",
      "11111111 Storage Blob Data Contributor curated ServicePrincipal",
      "22222222 Storage Blob Data Reader landing ServicePrincipal",
      "22222222 Storage Blob Data Contributor curated ServicePrincipal",
      "22222222 Storage Blob Data Reader curated looked up",
      "33333333 Storage Blob Data Reader curated looked up",
    ])
    error_message = "each list gives its roles and no more; writers must be service principals, readers may be groups"
  }

  assert {
    condition     = alltrue([for grant in azurerm_role_assignment.identities : contains([for c in azurerm_storage_container.data : c.id], grant.scope)])
    error_message = "every grant is on a data container, never wider"
  }

  assert {
    condition     = azurerm_synapse_workspace_sql_aad_admin.this[0].object_id == "44444444-aaaa-bbbb-cccc-444444444444" && azurerm_synapse_workspace_sql_aad_admin.this[0].tenant_id == "00000000-0000-0000-0000-000000000000" && azurerm_synapse_workspace_sql_aad_admin.this[0].synapse_workspace_id == azurerm_synapse_workspace.this.id
    error_message = "the administrator of the SQL endpoint is the one named"
  }

  assert {
    condition     = azurerm_synapse_workspace_aad_admin.this[0].object_id == "44444444-aaaa-bbbb-cccc-444444444444" && azurerm_synapse_workspace_aad_admin.this[0].tenant_id == "00000000-0000-0000-0000-000000000000" && azurerm_synapse_workspace_aad_admin.this[0].synapse_workspace_id == azurerm_synapse_workspace.this.id
    error_message = "the workspace's Entra administrator is the same one"
  }

  # Azure refuses this grant for a person or a group, and the administrators wait for it.
  assert {
    condition     = "${azurerm_role_assignment.sql_admin[0].principal_id} ${azurerm_role_assignment.sql_admin[0].principal_type} ${azurerm_role_assignment.sql_admin[0].role_definition_name} ${azurerm_role_assignment.sql_admin[0].scope}" == "44444444-aaaa-bbbb-cccc-444444444444 ServicePrincipal Storage Blob Data Reader ${azurerm_storage_container.data["curated"].id}"
    error_message = "sql_admin is granted reading of curated as a service principal"
  }
}

# Azure takes one grant of a role to an identity on a scope: a reader who is also sql_admin has it
# already.
run "admin_is_a_reader" {
  variables {
    reader_identities = ["33333333-aaaa-bbbb-cccc-333333333333", "44444444-aaaa-bbbb-cccc-444444444444"]
    sql_admin         = "44444444-aaaa-bbbb-cccc-444444444444"
  }

  assert {
    condition     = [for grant in azurerm_role_assignment.identities : grant.principal_id] == ["33333333-aaaa-bbbb-cccc-333333333333"] && azurerm_role_assignment.sql_admin[0].principal_id == "44444444-aaaa-bbbb-cccc-444444444444"
    error_message = "the administrator is not granted the same role on curated twice"
  }
}

# Every setting with a value that is no default. What reaches the modules is for tests/wiring.yaml.
# Another name in the same state would be refused, as it is for a team.
run "wiring" {
  state_key = "lake"

  variables {
    name               = "lake"
    archive_after_days = 45
    subnet             = "data"
    private_dns_zones = {
      "privatelink.blob.core.windows.net" = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"
      "privatelink.dfs.core.windows.net"  = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns/providers/Microsoft.Network/privateDnsZones/privatelink.dfs.core.windows.net"
      "privatelink.sql.azuresynapse.net"  = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns/providers/Microsoft.Network/privateDnsZones/privatelink.sql.azuresynapse.net"
    }
  }

  assert {
    condition     = local.subnet_id == "${var.context.network.id}/subnets/data" && azurerm_resource_group.this.name == "acme-orders-dev-lake" && startswith(azurerm_synapse_workspace.this.name, "acmeordersdevlake")
    error_message = "the subnet is the one named, and name keeps two uses apart"
  }
}

# The longest name that may be given stays within the limits.
run "long_name" {
  state_key = "long"

  variables {
    name = "abcdefghij-abcdefghi"
  }

  assert {
    condition     = length(azurerm_synapse_workspace.this.name) <= 50 && can(regex("^[a-z0-9]+$", azurerm_synapse_workspace.this.name))
    error_message = "a workspace name is at most 50 letters and digits here"
  }
}

run "no_factory_name" {
  state_key = "factory"
  command   = plan

  variables {
    context = {
      boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "33333333-3333-3333-3333-333333333333", app = "orders", env = "dev", region = "eastus" }
      naming   = { pattern = "{resource}-acme" }
      tags     = {}
      network  = { id = "/x/a", subnets = ["/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/apps"] }
    }
    name = "factory-x"
  }

  expect_failures = [azurerm_synapse_workspace.this]
}

run "refuses" {
  state_key = "refuses"
  command   = plan

  variables {
    name                 = "A"
    archive_after_days   = 29
    ingest_identities    = ["group:11111111-aaaa-bbbb-cccc-111111111111"]
    transform_identities = ["22222222-AAAA-bbbb-cccc-222222222222"]
    reader_identities    = ["someone@acme.com"]
    sql_admin            = "admin"
    subnet               = "elsewhere"
  }

  expect_failures = [var.name, var.archive_after_days, var.ingest_identities, var.transform_identities, var.reader_identities, var.sql_admin, var.subnet]
}
