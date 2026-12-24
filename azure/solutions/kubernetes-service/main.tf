locals {
  # The validation of subnet makes sure that it exists.
  subnets   = { for id in var.context.network.subnets : split("/", id)[10] => id }
  subnet_id = var.subnet == null ? var.context.network.subnets[0] : local.subnets[var.subnet]
  subnet    = split("/", local.subnet_id)
}

# The way out is looked up before anything is made: Azure would refuse the cluster only at the end, and
# leave a failed one behind.
data "azurerm_subnet" "this" {
  name                 = local.subnet[10]
  virtual_network_name = local.subnet[8]
  resource_group_name  = local.subnet[4]

  lifecycle {
    postcondition {
      condition     = try(length(self.route_table_id) > 0, false)
      error_message = "The subnet ${local.subnet[10]} has no route table. The network team gives it one that sends 0.0.0.0/0 to a firewall: the cluster gets no public address to go out by."
    }
  }
}

data "azurerm_route_table" "this" {
  name                = split("/", data.azurerm_subnet.this.route_table_id)[8]
  resource_group_name = split("/", data.azurerm_subnet.this.route_table_id)[4]

  lifecycle {
    postcondition {
      condition     = anytrue([for route in self.route : route.address_prefix == "0.0.0.0/0" && contains(["VirtualAppliance", "VirtualNetworkGateway"], route.next_hop_type)])
      error_message = "The route table of the subnet ${local.subnet[10]} has no route for 0.0.0.0/0 to a firewall or gateway, which the cluster needs to go out. The network team adds one."
    }
  }
}

data "azurerm_client_config" "this" {}

# Not every region has zones.
data "azurerm_location" "this" {
  location = var.context.boundary.region
}

# Room for "_nodes" within the 80 characters Azure allows for the group of the nodes.
module "group_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 74
}

# The cluster, its DNS prefix, which is the shortest, and the identities.
module "resource_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 54
}

resource "azurerm_resource_group" "this" {
  name     = module.group_name.value
  location = var.context.boundary.region
  tags     = var.context.tags
}

# What the cluster itself runs as. The only right given here is to put nodes and load balancers in the subnet;
# AKS adds its own on the node group.
module "control_plane" {
  source = "../../modules/workload-identity"

  context        = var.context
  resource_group = azurerm_resource_group.this.name
  name           = "${module.resource_name.value}-cluster"
  grants = {
    subnet = { scope = local.subnet_id, role = "factory-subnet-join-${var.context.boundary.id}" }
  }
}

module "backend" {
  source = "../../modules/object-store"

  context        = var.context
  resource_group = azurerm_resource_group.this.name
  name           = var.name
  containers     = ["data"]
}

# What the workload signs in as. Its only right is on this storage account.
module "workload" {
  source = "../../modules/workload-identity"

  context        = var.context
  resource_group = azurerm_resource_group.this.name
  name           = module.resource_name.value
  grants = {
    storage = { scope = module.backend.id, role = "Storage Blob Data Contributor" }
  }
}

# Azure takes a while to know a grant everywhere, and a cluster that fails for it stays behind.
resource "time_sleep" "granted" {
  create_duration = "60s"

  depends_on = [module.control_plane]
}

# Without this, a change of subnet would only fail halfway, with the old subnet's grant gone.
resource "terraform_data" "subnet" {
  input = { use = var.name, subnet = local.subnet_id }
}

resource "azurerm_kubernetes_cluster" "this" {
  name                = module.resource_name.value
  resource_group_name = azurerm_resource_group.this.name
  location            = var.context.boundary.region
  dns_prefix          = module.resource_name.value
  sku_tier            = "Standard" # Free has no promise of being up

  # AKS makes this group and gives it these tags, which the account's policy asks for. A name has no
  # underscore, so this is no other use's group.
  node_resource_group = "${module.group_name.value}_nodes"
  tags                = var.context.tags

  # The API server has a private address only, and its name is in public DNS. A private zone would need
  # rights that the deploy identity cannot give, for an identity that does not exist before the run.
  private_cluster_enabled             = true
  private_dns_zone_id                 = "None"
  private_cluster_public_fqdn_enabled = true
  run_command_enabled                 = false # a way in from the internet, through Azure's API

  # Sign-in with Entra ID, rights by Azure roles.
  local_account_disabled            = true
  role_based_access_control_enabled = true
  azure_active_directory_role_based_access_control {
    azure_rbac_enabled = true
    tenant_id          = data.azurerm_client_config.this.tenant_id
  }

  oidc_issuer_enabled       = true
  workload_identity_enabled = true

  # Unused images are removed once a week. Both are set, since Azure returns them.
  image_cleaner_enabled        = true
  image_cleaner_interval_hours = 168

  # Without a version Azure keeps the cluster on a supported one. With one, it only gets its fixes.
  kubernetes_version        = var.kubernetes_version
  automatic_upgrade_channel = var.kubernetes_version == null ? "stable" : "patch"
  node_os_upgrade_channel   = "NodeImage"

  maintenance_window_auto_upgrade {
    frequency   = "Weekly"
    interval    = 1
    day_of_week = "Saturday"
    start_time  = "08:00"
    utc_offset  = "+00:00"
    duration    = 8
  }

  maintenance_window_node_os {
    frequency   = "Weekly"
    interval    = 1
    day_of_week = "Sunday"
    start_time  = "08:00"
    utc_offset  = "+00:00"
    duration    = 8
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [module.control_plane.id]
  }

  # For the cluster's own parts. No host_encryption_enabled: it needs a feature registered in each
  # subscription.
  default_node_pool {
    name                         = "system"
    vm_size                      = "Standard_D4s_v5" # Azure asks for four vCPUs here, and no B series
    node_count                   = 2
    zones                        = length(data.azurerm_location.this.zone_mappings) == 0 ? null : data.azurerm_location.this.zone_mappings[*].logical_zone
    vnet_subnet_id               = local.subnet_id
    orchestrator_version         = var.kubernetes_version
    only_critical_addons_enabled = true

    # What Azure sets by itself. Left out, every plan would show a change.
    upgrade_settings {
      max_surge = "10%"
    }
  }

  # Azure makes and removes the nodes for everything else.
  node_provisioning_profile {
    mode               = "Auto"
    default_node_pools = "Auto"
  }

  # Pods get addresses of the cluster's own, from the range for shared address space: Azure's default
  # ranges are ones a company often uses.
  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_data_plane  = "cilium"
    network_policy      = "cilium"
    load_balancer_sku   = "standard"
    outbound_type       = "userDefinedRouting" # any other makes a public address
    pod_cidr            = "100.64.0.0/16"
    service_cidr        = "100.65.0.0/16"
    dns_service_ip      = "100.65.0.10"
  }

  # Azure Files makes storage accounts with shared keys, which are denied.
  storage_profile {
    file_driver_enabled = false
  }

  # The modules also put the cluster first in a removal: it stops there, since Azure refuses to delete the
  # cluster, with the workload's storage and its rights on it still in place.
  depends_on = [
    data.azurerm_route_table.this,
    module.backend,
    module.workload,
    module.control_plane,
    time_sleep.granted,
  ]

  lifecycle {
    prevent_destroy      = true
    replace_triggered_by = [terraform_data.subnet]

    ignore_changes = [
      # A region can gain zones later, and other zones would mean other machines.
      default_node_pool[0].zones,
      # A company's policies switch these on after the cluster is made. A run must not switch them off.
      azure_policy_enabled,
      microsoft_defender,
      monitor_metrics,
      oms_agent,
      # Set by hand to force an upgrade. The provider can't unset it, so every run would fail.
      upgrade_override,
    ]
  }
}

resource "azurerm_federated_identity_credential" "workload" {
  name                      = module.resource_name.value
  user_assigned_identity_id = module.workload.id
  issuer                    = azurerm_kubernetes_cluster.this.oidc_issuer_url
  subject                   = "system:serviceaccount:${var.namespace}:${var.service_account}"
  audience                  = ["api://AzureADTokenExchange"]
}

# The deployers' grants are numbered, not keyed by ID: the ID of an identity made in the same run is not known
# in the plan. So a change of the list moves grants from one number to another, and Azure refuses a grant
# that is still there. This is replaced with the list, which removes every grant before any is made.
resource "terraform_data" "deployers" {
  triggers_replace = { use = var.name, ids = [for id in var.deployers : lower(id)] }
}

# Writing is in the workload's namespace alone: with it in kube-system, a deployer would be close to
# administrator.
resource "azurerm_role_assignment" "deployer_writer" {
  count = length(var.deployers)

  scope                = "${azurerm_kubernetes_cluster.this.id}/namespaces/${var.namespace}"
  role_definition_name = "Azure Kubernetes Service RBAC Writer"
  principal_id         = lower(var.deployers[count.index])
  # Azure refuses a person or a group under this type.
  principal_type = "ServicePrincipal"

  lifecycle {
    replace_triggered_by = [terraform_data.deployers]

    # The run signs in as the deploy identity, whose code comes from the team's repository. It cannot grant
    # itself anything, so without this a run would fail halfway.
    precondition {
      condition     = lower(var.deployers[count.index]) != lower(data.azurerm_client_config.this.object_id)
      error_message = "deployers must not name the identity that runs this, which is the deploy identity. Name the identity of your runner."
    }
  }
}

# Fetching the cluster's address and sign-in settings. No right inside it.
resource "azurerm_role_assignment" "deployer_user" {
  count = length(var.deployers)

  scope                = azurerm_kubernetes_cluster.this.id
  role_definition_name = "Azure Kubernetes Service Cluster User Role"
  principal_id         = lower(var.deployers[count.index])
  principal_type       = "ServicePrincipal"

  lifecycle {
    replace_triggered_by = [terraform_data.deployers]
  }
}
