mock_provider "azurerm" {
  source = "../../mocks"
}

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
        "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/data",
      ]
    }
    guardrails = { public_ip = { value = "denied", enforced_by = "cloud" } }
  }
}

run "private" {
  command = plan

  assert {
    condition     = azurerm_kubernetes_cluster.this.private_cluster_enabled == true
    error_message = "the API server must have no public address"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.network_profile[0].outbound_type == "userDefinedRouting"
    error_message = "any other way out makes a public address"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.default_node_pool[0].node_public_ip_enabled != true
    error_message = "nodes must have no public address"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.run_command_enabled == false
    error_message = "commands must not reach the cluster from the internet through Azure's API"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.private_dns_zone_id == "None" && azurerm_kubernetes_cluster.this.private_cluster_public_fqdn_enabled == true
    error_message = "without a private zone the name must be in public DNS, or not even the nodes find the API server"
  }
}

run "sign_in" {
  command = plan

  assert {
    condition     = azurerm_kubernetes_cluster.this.local_account_disabled == true
    error_message = "local accounts are long-lived keys"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.role_based_access_control_enabled == true && azurerm_kubernetes_cluster.this.azure_active_directory_role_based_access_control[0].azure_rbac_enabled == true && azurerm_kubernetes_cluster.this.azure_active_directory_role_based_access_control[0].tenant_id == "00000000-0000-0000-0000-000000000000" && azurerm_kubernetes_cluster.this.azure_active_directory_role_based_access_control[0].admin_group_object_ids == null
    error_message = "sign-in is Entra ID, rights are Azure roles, and no group is administrator"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.oidc_issuer_enabled == true && azurerm_kubernetes_cluster.this.workload_identity_enabled == true
    error_message = "the workload signs in through the cluster's issuer"
  }

  assert {
    condition     = length(azurerm_role_assignment.deployer_writer) == 0 && length(azurerm_role_assignment.deployer_user) == 0
    error_message = "by default nobody may deploy into the cluster"
  }
}

run "network" {
  command = plan

  assert {
    condition     = azurerm_kubernetes_cluster.this.default_node_pool[0].vnet_subnet_id == "${var.context.network.id}/subnets/apps"
    error_message = "by default the nodes are in the network's first subnet"
  }

  assert {
    condition     = data.azurerm_subnet.this.name == "apps" && data.azurerm_subnet.this.virtual_network_name == "shared-dev" && data.azurerm_subnet.this.resource_group_name == "network"
    error_message = "the route must be looked up on the nodes' own subnet"
  }

  assert {
    condition     = data.azurerm_route_table.this.name == "to-firewall" && data.azurerm_route_table.this.resource_group_name == "network"
    error_message = "the route must be looked up in the subnet's own route table"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.network_profile[0].network_policy == "cilium" && azurerm_kubernetes_cluster.this.network_profile[0].network_data_plane == "cilium" && azurerm_kubernetes_cluster.this.network_profile[0].network_plugin == "azure" && azurerm_kubernetes_cluster.this.network_profile[0].network_plugin_mode == "overlay"
    error_message = "network policies must be enforced, and pods must take no address of the company's"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.network_profile[0].pod_cidr == "100.64.0.0/16" && azurerm_kubernetes_cluster.this.network_profile[0].service_cidr == "100.65.0.0/16" && azurerm_kubernetes_cluster.this.network_profile[0].dns_service_ip == "100.65.0.10"
    error_message = "Azure's default ranges are ones a company network often uses"
  }
}

run "nodes" {
  command = plan

  assert {
    condition     = azurerm_kubernetes_cluster.this.node_provisioning_profile[0].mode == "Auto" && azurerm_kubernetes_cluster.this.node_provisioning_profile[0].default_node_pools == "Auto"
    error_message = "Azure must make the nodes that workloads need"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.default_node_pool[0].only_critical_addons_enabled == true && azurerm_kubernetes_cluster.this.default_node_pool[0].node_count == 2 && azurerm_kubernetes_cluster.this.default_node_pool[0].vm_size == "Standard_D4s_v5"
    error_message = "the cluster's own parts have two nodes to themselves"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.default_node_pool[0].zones == toset(["1", "2", "3"])
    error_message = "the nodes must be spread over the region's zones"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.tags == tomap({ app = "orders" }) && azurerm_kubernetes_cluster.this.node_resource_group == "acme-orders-dev-cluster_nodes"
    error_message = "AKS copies the tags to the group of the nodes, which the account's policy refuses without them"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.storage_profile[0].file_driver_enabled == false
    error_message = "the driver for Azure Files needs storage keys, which are denied"
  }
}

# Left out, Azure's own value shows as a change in every plan.
run "image_cleaner" {
  command = plan

  assert {
    condition     = azurerm_kubernetes_cluster.this.image_cleaner_enabled == true && azurerm_kubernetes_cluster.this.image_cleaner_interval_hours == 168
    error_message = "unused images must be removed weekly, as written"
  }
}

run "no_zones" {
  command = plan

  override_data {
    target = data.azurerm_location.this
    values = { zone_mappings = [] }
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.default_node_pool[0].zones == null
    error_message = "a region without zones must work"
  }
}

run "upgrades" {
  command = plan

  assert {
    condition     = azurerm_kubernetes_cluster.this.automatic_upgrade_channel == "stable" && azurerm_kubernetes_cluster.this.node_os_upgrade_channel == "NodeImage"
    error_message = "without a version the cluster must stay supported by itself"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.maintenance_window_auto_upgrade[0].day_of_week == "Saturday" && azurerm_kubernetes_cluster.this.maintenance_window_node_os[0].day_of_week == "Sunday"
    error_message = "upgrades belong at the weekend"
  }
}

run "pinned" {
  command = plan

  variables {
    kubernetes_version = "1.34"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.kubernetes_version == "1.34" && azurerm_kubernetes_cluster.this.default_node_pool[0].orchestrator_version == "1.34" && azurerm_kubernetes_cluster.this.automatic_upgrade_channel == "patch"
    error_message = "a pinned cluster must get fixes and stay on its version, control plane and nodes alike"
  }
}

# Two identities, told apart. What reaches the modules is for tests/wiring.yaml.
run "wiring" {
  state_key = "wiring"

  variables {
    name            = "one"
    namespace       = "shop"
    service_account = "web"
    subnet          = "data"
    deployers       = ["ABCDEF01-0000-0000-0000-000000000001", "abcdef01-0000-0000-0000-000000000002"]
  }

  override_resource {
    target = module.control_plane.azurerm_user_assigned_identity.this
    values = {
      id           = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.ManagedIdentity/userAssignedIdentities/control-plane"
      client_id    = "11111111-cccc-1111-1111-111111111111"
      principal_id = "11111111-aaaa-1111-1111-111111111111"
    }
  }

  override_resource {
    target = module.workload.azurerm_user_assigned_identity.this
    values = {
      id           = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/mock/providers/Microsoft.ManagedIdentity/userAssignedIdentities/workload"
      client_id    = "22222222-cccc-2222-2222-222222222222"
      principal_id = "22222222-bbbb-2222-2222-222222222222"
    }
  }

  assert {
    condition     = azurerm_federated_identity_credential.workload.subject == "system:serviceaccount:shop:web" && azurerm_federated_identity_credential.workload.issuer == azurerm_kubernetes_cluster.this.oidc_issuer_url && azurerm_federated_identity_credential.workload.audience == tolist(["api://AzureADTokenExchange"])
    error_message = "only the one service account in the one namespace of this cluster may sign in"
  }

  assert {
    condition     = endswith(azurerm_federated_identity_credential.workload.user_assigned_identity_id, "/workload")
    error_message = "the workload must get its own identity, not the cluster's"
  }

  assert {
    condition     = one(azurerm_kubernetes_cluster.this.identity[0].identity_ids) == module.control_plane.id && azurerm_kubernetes_cluster.this.identity[0].type == "UserAssigned" && endswith(module.control_plane.id, "/control-plane")
    error_message = "the cluster must run as the identity that may join the subnet"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.default_node_pool[0].vnet_subnet_id == "${var.context.network.id}/subnets/data"
    error_message = "the subnet must be the one named"
  }

  assert {
    condition = jsonencode(module.control_plane.grants) == jsonencode({
      subnet = { scope = "${var.context.network.id}/subnets/data", role = "factory-subnet-join-acme-orders-dev" }
    })
    error_message = "the cluster's identity is given the right to join the subnet, and no other"
  }

  assert {
    condition = jsonencode(module.workload.grants) == jsonencode({
      storage = { scope = module.backend.id, role = "Storage Blob Data Contributor" }
    })
    error_message = "the workload's identity is given its storage account, and nothing else"
  }

  assert {
    condition = [for grant in azurerm_role_assignment.deployer_writer : [grant.role_definition_name, grant.principal_id, grant.principal_type, grant.scope]] == [
      for id in ["abcdef01-0000-0000-0000-000000000001", "abcdef01-0000-0000-0000-000000000002"] :
      ["Azure Kubernetes Service RBAC Writer", id, "ServicePrincipal", "${azurerm_kubernetes_cluster.this.id}/namespaces/shop"]
    ]
    error_message = "a deployer may write in the workload's namespace of this cluster alone, and is no person or group"
  }

  assert {
    condition = [for grant in azurerm_role_assignment.deployer_user : [grant.role_definition_name, grant.principal_id, grant.principal_type, grant.scope]] == [
      for id in ["abcdef01-0000-0000-0000-000000000001", "abcdef01-0000-0000-0000-000000000002"] :
      ["Azure Kubernetes Service Cluster User Role", id, "ServicePrincipal", azurerm_kubernetes_cluster.this.id]
    ]
    error_message = "a deployer may fetch how to reach this cluster, and no other"
  }

  assert {
    condition     = jsonencode(terraform_data.deployers.triggers_replace.ids) == jsonencode(["abcdef01-0000-0000-0000-000000000001", "abcdef01-0000-0000-0000-000000000002"])
    error_message = "a change of the list must remove every grant before one is made"
  }

  assert {
    condition     = output.workload_identity == "22222222-cccc-2222-2222-222222222222" && output.cluster_name == "acme-orders-dev-one" && output.cluster_endpoint == "https://mock-abcd1234.hcp.eastus.azmk8s.io" && startswith(output.backend_storage, "acmeordersdevone")
    error_message = "the outputs must be the cluster's, the workload's client ID and the storage account's name"
  }

  assert {
    condition     = azurerm_resource_group.this.name == "acme-orders-dev-one" && azurerm_resource_group.this.location == "eastus" && azurerm_resource_group.this.tags == tomap({ app = "orders" })
    error_message = "the group must follow the naming pattern and carry the tags"
  }
}

run "no_route_table" {
  command = plan

  override_data {
    target = data.azurerm_subnet.this
    values = { route_table_id = "" }
  }

  expect_failures = [data.azurerm_subnet.this]
}

run "no_default_route" {
  command = plan

  override_data {
    target = data.azurerm_route_table.this
    values = { route = [{ name = "office", address_prefix = "10.0.0.0/8", next_hop_type = "VirtualAppliance", next_hop_in_ip_address = "10.0.0.4" }] }
  }

  expect_failures = [data.azurerm_route_table.this]
}

run "route_to_the_internet" {
  command = plan

  override_data {
    target = data.azurerm_route_table.this
    values = { route = [{ name = "out", address_prefix = "0.0.0.0/0", next_hop_type = "Internet", next_hop_in_ip_address = "" }] }
  }

  expect_failures = [data.azurerm_route_table.this]
}

# A hop inside the network is no way out.
run "route_to_the_network_itself" {
  command = plan

  override_data {
    target = data.azurerm_route_table.this
    values = { route = [{ name = "out", address_prefix = "0.0.0.0/0", next_hop_type = "VnetLocal", next_hop_in_ip_address = "" }] }
  }

  expect_failures = [data.azurerm_route_table.this]
}

run "route_to_a_gateway" {
  command = plan

  override_data {
    target = data.azurerm_route_table.this
    values = { route = [{ name = "out", address_prefix = "0.0.0.0/0", next_hop_type = "VirtualNetworkGateway", next_hop_in_ip_address = "" }] }
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.network_profile[0].outbound_type == "userDefinedRouting"
    error_message = "a route to the company's gateway is a way out"
  }
}

run "unknown_subnet" {
  command = plan

  variables {
    subnet = "elsewhere"
  }

  expect_failures = [var.subnet]
}

run "kubernetes_namespace" {
  command = plan

  variables {
    namespace = "kube-system"
  }

  expect_failures = [var.namespace]
}

# Azure refuses the same grant twice, and an ID is the same in either case.
run "same_deployer_twice" {
  command = plan

  variables {
    deployers = ["ABCDEF01-0000-0000-0000-000000000001", "abcdef01-0000-0000-0000-000000000001"]
  }

  expect_failures = [var.deployers]
}

run "wired_deployer" {
  command = plan

  module {
    source = "./tests/wired"
  }

  assert {
    condition     = output.cluster_name == "acme-orders-dev-cluster"
    error_message = "an identity that does not exist yet can be named in deployers"
  }
}

# Storage account names are unique in all of Azure: the same names in another subscription must differ.
run "second_subscription" {
  command = plan

  variables {
    context = {
      boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "44444444-4444-4444-4444-444444444444", app = "orders", env = "dev", region = "eastus" }
      naming   = { pattern = "acme-orders-dev-{resource}" }
      tags     = {}
      network = {
        id      = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev"
        subnets = ["/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/apps"]
      }
    }
  }

  assert {
    condition     = endswith(output.backend_storage, substr(sha256("44444444-4444-4444-4444-444444444444"), 0, 6))
    error_message = "the account's name must carry a hash of the subscription"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.default_node_pool[0].vnet_subnet_id == "${var.context.network.id}/subnets/apps"
    error_message = "the nodes must be in this subscription's network"
  }
}

run "bad_version" {
  command = plan

  variables {
    kubernetes_version = "1.34.2"
  }

  expect_failures = [var.kubernetes_version]
}

# The pipeline runs as the deploy identity, whose code comes from the team's repository.
run "deploy_identity_as_deployer" {
  command = plan

  override_data {
    target = data.azurerm_client_config.this
    values = { tenant_id = "00000000-0000-0000-0000-000000000000", object_id = "abcdef01-0000-0000-0000-000000000009" }
  }

  variables {
    deployers = ["88888888-8888-8888-8888-888888888888", "ABCDEF01-0000-0000-0000-000000000009"]
  }

  expect_failures = [azurerm_role_assignment.deployer_writer]
}

run "bad_deployer" {
  command = plan

  variables {
    deployers = ["orders-runner"]
  }

  expect_failures = [var.deployers]
}

# A long pattern: Azure allows 54 characters of DNS prefix and 80 of node group.
run "long_name" {
  command = plan

  variables {
    context = {
      boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "33333333-3333-3333-3333-333333333333", app = "orders", env = "dev", region = "eastus" }
      naming   = { pattern = "acme-orders-and-fulfilment-platform-for-the-wholesale-division-{resource}-europe" }
      tags     = {}
      network = {
        id      = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev"
        subnets = ["/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/apps"]
      }
    }
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.this.name) <= 63 && length(azurerm_kubernetes_cluster.this.dns_prefix) <= 54 && length(azurerm_kubernetes_cluster.this.node_resource_group) <= 80 && length(azurerm_federated_identity_credential.workload.name) <= 120 && length(output.backend_storage) <= 24
    error_message = "the names must fit"
  }

  # Cut names end in a hash of the full one, so two uses stay apart.
  assert {
    condition     = can(regex("-[0-9a-f]{6}$", azurerm_kubernetes_cluster.this.name)) && can(regex("-[0-9a-f]{6}_nodes$", azurerm_kubernetes_cluster.this.node_resource_group))
    error_message = "a cut name must keep a hash of the full one"
  }
}
