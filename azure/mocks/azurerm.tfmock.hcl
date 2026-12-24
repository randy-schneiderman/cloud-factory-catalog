# Values for what the simulated provider computes. The provider parses the IDs it is given, so each
# must be a valid ARM ID, and each kind has its own, or a test could not tell two of them apart.
# Anything not listed is random text: add a kind when something reads its ID.
#
# 33333333-... is the subscription of the test company's network, so a new subscription gets it.

mock_data "azurerm_client_config" {
  defaults = {
    tenant_id       = "00000000-0000-0000-0000-000000000000"
    subscription_id = "33333333-3333-3333-3333-333333333333"
    client_id       = "55555555-5555-5555-5555-555555555555"
    object_id       = "66666666-6666-6666-6666-666666666666"
  }
}

mock_resource "azurerm_subscription" {
  defaults = {
    id              = "/providers/Microsoft.Subscription/aliases/acme-orders-dev"
    subscription_id = "33333333-3333-3333-3333-333333333333"
    tenant_id       = "00000000-0000-0000-0000-000000000000"
  }
}

mock_resource "azurerm_management_group" {
  defaults = {
    id = "/providers/Microsoft.Management/managementGroups/acme-mock"
  }
}

mock_resource "azurerm_resource_group" {
  defaults = {
    id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock"
  }
}

mock_resource "azurerm_user_assigned_identity" {
  defaults = {
    id           = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.ManagedIdentity/userAssignedIdentities/mock"
    client_id    = "77777777-7777-7777-7777-777777777777"
    principal_id = "88888888-8888-8888-8888-888888888888"
    tenant_id    = "00000000-0000-0000-0000-000000000000"
  }
}

mock_resource "azurerm_role_assignment" {
  defaults = {
    id = "/subscriptions/33333333-3333-3333-3333-333333333333/providers/Microsoft.Authorization/roleAssignments/99999999-9999-9999-9999-999999999999"
  }
}

# As the provider does it, `id` is the definition's ARM ID, a `|` and its scope. Role assignments and
# conditions take `role_definition_resource_id`, the plain ARM ID.
mock_resource "azurerm_role_definition" {
  defaults = {
    id                          = "/subscriptions/33333333-3333-3333-3333-333333333333/providers/Microsoft.Authorization/roleDefinitions/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa|/subscriptions/33333333-3333-3333-3333-333333333333"
    role_definition_id          = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    role_definition_resource_id = "/subscriptions/33333333-3333-3333-3333-333333333333/providers/Microsoft.Authorization/roleDefinitions/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
  }
}

mock_data "azurerm_role_definition" {
  defaults = {
    id                 = "/subscriptions/33333333-3333-3333-3333-333333333333/providers/Microsoft.Authorization/roleDefinitions/bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"
    role_definition_id = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"
  }
}

mock_data "azurerm_policy_definition_built_in" {
  defaults = {
    id = "/providers/Microsoft.Authorization/policyDefinitions/cccccccc-cccc-cccc-cccc-cccccccccccc"
  }
}

mock_data "azurerm_location" {
  defaults = {
    zone_mappings = [
      { logical_zone = "1", physical_zone = "eastus-az1" },
      { logical_zone = "2", physical_zone = "eastus-az3" },
      { logical_zone = "3", physical_zone = "eastus-az2" },
    ]
  }
}

mock_data "azurerm_subnet" {
  defaults = {
    route_table_id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/routeTables/to-firewall"
  }
}

mock_data "azurerm_route_table" {
  defaults = {
    route = [{ name = "out", address_prefix = "0.0.0.0/0", next_hop_type = "VirtualAppliance", next_hop_in_ip_address = "10.0.0.4" }]
  }
}

mock_resource "azurerm_kubernetes_cluster" {
  defaults = {
    id              = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.ContainerService/managedClusters/mock"
    fqdn            = "mock-abcd1234.hcp.eastus.azmk8s.io"
    oidc_issuer_url = "https://eastus.oic.prod-aks.azure.com/00000000-0000-0000-0000-000000000000/dddddddd-dddd-dddd-dddd-dddddddddddd/"
  }
}

mock_resource "azurerm_federated_identity_credential" {
  defaults = {
    id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.ManagedIdentity/userAssignedIdentities/mock/federatedIdentityCredentials/mock"
  }
}

mock_resource "azurerm_storage_account" {
  defaults = {
    id                    = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.Storage/storageAccounts/mockaccount"
    primary_blob_endpoint = "https://mockaccount.blob.core.windows.net/"
    primary_dfs_endpoint  = "https://mockaccount.dfs.core.windows.net/"
  }
}

mock_resource "azurerm_storage_container" {
  defaults = {
    id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.Storage/storageAccounts/mockaccount/blobServices/default/containers/mock"
  }
}

mock_resource "azurerm_private_endpoint" {
  defaults = {
    id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.Network/privateEndpoints/mock"
  }
}

mock_resource "azurerm_policy_definition" {
  defaults = {
    id = "/providers/Microsoft.Management/managementGroups/acme-mock/providers/Microsoft.Authorization/policyDefinitions/mock"
  }
}

mock_resource "azurerm_container_app_environment" {
  defaults = {
    id                = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.App/managedEnvironments/mock"
    default_domain    = "mock-00000000.eastus.azurecontainerapps.io"
    static_ip_address = "10.20.1.4"
  }
}

mock_resource "azurerm_container_app" {
  defaults = {
    id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.App/containerApps/mock"
    ingress = {
      fqdn = "api.mock-00000000.eastus.azurecontainerapps.io"
    }
  }
}

mock_resource "azurerm_postgresql_flexible_server" {
  defaults = {
    id   = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.DBforPostgreSQL/flexibleServers/mockserver"
    fqdn = "mockserver.postgres.database.azure.com"
  }
}

mock_resource "azurerm_private_dns_zone" {
  defaults = {
    id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.Network/privateDnsZones/mock"
  }
}

mock_resource "azurerm_network_interface" {
  defaults = {
    id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.Network/networkInterfaces/mock"
  }
}

mock_resource "azurerm_network_security_group" {
  defaults = {
    id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.Network/networkSecurityGroups/mock"
  }
}

mock_resource "azurerm_linux_virtual_machine" {
  defaults = {
    id                 = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.Compute/virtualMachines/mock"
    private_ip_address = "10.20.1.5"
  }
}

mock_resource "azurerm_recovery_services_vault" {
  defaults = {
    id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.RecoveryServices/vaults/mock"
  }
}

mock_resource "azurerm_backup_policy_vm" {
  defaults = {
    id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.RecoveryServices/vaults/mock/backupPolicies/mock"
  }
}

mock_resource "azurerm_synapse_workspace" {
  defaults = {
    id                     = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.Synapse/workspaces/mockworkspace"
    connectivity_endpoints = { sqlOnDemand = "mockworkspace-ondemand.sql.azuresynapse.net" }
    identity               = { principal_id = "12121212-1212-1212-1212-121212121212", tenant_id = "00000000-0000-0000-0000-000000000000" }
  }
}

mock_resource "azurerm_cognitive_account" {
  defaults = {
    id       = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.CognitiveServices/accounts/mock"
    endpoint = "https://mock.openai.azure.com/"
  }
}

mock_resource "azurerm_search_service" {
  defaults = {
    id       = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.Search/searchServices/mock"
    endpoint = "https://mock.search.windows.net"
  }
}
