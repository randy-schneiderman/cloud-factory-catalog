# Each guardrail as Azure Policy on this one subscription, always with the effect Deny. A guardrail
# whose value restricts nothing has none.

# Microsoft's built-in policies, by the ID of their definition, which is the same in every tenant.
# Display names can change. The IDs, parameters and rules were checked in github.com/Azure/azure-policy.
locals {
  deny = { effect = { value = "Deny" } }

  built_in = merge(
    {
      regions = {
        guardrail  = "allowed_regions"
        title      = "Allowed locations"
        definition = "e56962a6-4747-49cd-b67b-bf8b01975c4c"
        parameters = merge(local.deny, { listOfAllowedLocations = { value = sort(distinct(var.guardrails.allowed_regions)) } })
      }
      resource-group-regions = {
        guardrail  = "allowed_regions"
        title      = "Allowed locations for resource groups"
        definition = "e765b5de-1225-4ba3-bd56-1ac6695af988"
        parameters = merge(local.deny, { listOfAllowedLocations = { value = sort(distinct(var.guardrails.allowed_regions)) } })
      }

      # An account names its regions inside itself, where "Allowed locations" does not look.
      cosmos-regions = {
        guardrail  = "allowed_regions"
        title      = "Azure Cosmos DB allowed locations"
        definition = "0473574d-2d43-4217-aefe-941fcdf7e684"
        parameters = { policyEffect = { value = "Deny" }, listOfAllowedLocations = { value = sort(distinct(var.guardrails.allowed_regions)) } }
      }

      # Virtual machines, load balancers and most gateways are public only through one of the first two.
      # The others get addresses that Azure manages, which are no resource here, or bring the internet
      # to a private service without one.
      public-resources = {
        guardrail  = "public_ip"
        title      = "Not allowed resource types"
        definition = "6c112d4e-5bc7-47ae-a041-ea2d9dccd749"
        parameters = merge(local.deny, { listOfResourceTypesNotAllowed = { value = [
          "Microsoft.Network/publicIPAddresses",
          "Microsoft.Network/publicIPPrefixes",
          "Microsoft.Network/frontDoors",
          "Microsoft.Cdn/profiles",
          "Microsoft.Network/virtualWans",
          "Microsoft.Network/virtualHubs",
          "Microsoft.Network/vpnGateways",
          "Microsoft.Network/p2sVpnGateways",
          "Microsoft.Network/networkVirtualAppliances",
          "Microsoft.Network/azureFirewalls",
          "Microsoft.ApiManagement/service",
          "Microsoft.Web/staticSites",
        ] } })
      }
      container-environments = {
        guardrail  = "public_ip"
        title      = "Container Apps environment should disable public network access"
        definition = "d074ddf8-01a5-4b5e-a2b8-964aed452c0a"
        parameters = local.deny
      }
      container-instances = {
        guardrail  = "public_ip"
        title      = "Azure Container Instances container groups should disable public network access"
        definition = "f5727640-3711-4df4-bce5-3ba3ad4bad85"
        parameters = local.deny
      }
      container-registries = {
        guardrail  = "public_ip"
        title      = "Public network access should be disabled for Container registries"
        definition = "0fdf0491-d080-4575-b627-ad0e843cba0f"
        parameters = local.deny
      }
      search-services = {
        guardrail  = "public_ip"
        title      = "Azure AI Search services should disable public network access"
        definition = "ee980b6d-0eca-4501-8d54-f6290fd512c3"
        parameters = local.deny
      }
      synapse-workspaces = {
        guardrail  = "public_ip"
        title      = "Azure Synapse workspaces should disable public network access"
        definition = "38d8df46-cf4e-4073-8e03-48c24b29de0d"
        parameters = local.deny
      }
      app-service-apps = {
        guardrail  = "public_ip"
        title      = "App Service apps should disable public network access"
        definition = "1b5ef780-c53c-4a64-87f3-bb9c8c8094ba"
        parameters = local.deny
      }
      app-service-app-slots = {
        guardrail  = "public_ip"
        title      = "App Service app slots should disable public network access"
        definition = "701a595d-38fb-4a66-ae6d-fb3735217622"
        parameters = local.deny
      }
      function-apps = {
        guardrail  = "public_ip"
        title      = "Function apps should disable public network access"
        definition = "969ac98b-88a8-449f-883c-2e9adb123127"
        parameters = local.deny
      }
      function-app-slots = {
        guardrail  = "public_ip"
        title      = "Function app slots should disable public network access"
        definition = "11c82d0c-db9f-4d7b-97c5-f3f9aa957da2"
        parameters = local.deny
      }

      public-storage = {
        guardrail  = "public_storage"
        title      = "Storage account public access should be disallowed"
        definition = "4fa4b6c0-31ca-4c0d-b10d-24b96f62a751"
        parameters = local.deny
      }

      storage-keys = {
        guardrail  = "identity_keys"
        title      = "Storage accounts should prevent shared key access"
        definition = "8c6a50c6-9ffd-4ae7-986f-5fa6111f9a54"
        parameters = local.deny
      }
    },
    # This one always denies: it has no effect to choose.
    { for tag in var.guardrails.required_tags : "tag-${tag}" => {
      guardrail  = "required_tags"
      title      = "Require a tag on resource groups: ${tag}"
      definition = "96670d01-0a4d-4649-9c89-2d3abc0a5025"
      parameters = { tagName = { value = tag } }
    } },
  )

  policies = { for key, policy in local.built_in : key => {
    # A tag may hold characters that an assignment's name may not.
    name       = "factory-${policy.guardrail == "required_tags" ? "tag-${substr(sha256(key), 0, 12)}" : key}"
    title      = "Cloud factory, ${policy.guardrail}: ${policy.title}"
    definition = "/providers/Microsoft.Authorization/policyDefinitions/${policy.definition}"
    parameters = jsonencode(policy.parameters)
  } if !contains(["public_ip", "public_storage", "identity_keys"], policy.guardrail) || try(var.guardrails[policy.guardrail] == "denied", false) }
}

# A change of regions updates the assignment in place, so that it never lapses.
resource "azurerm_subscription_policy_assignment" "guardrail" {
  for_each = local.policies

  name                 = each.value.name
  display_name         = each.value.title
  subscription_id      = local.subscription
  policy_definition_id = each.value.definition
  parameters           = each.value.parameters
  enforce              = true

  depends_on = [time_sleep.placed]
}

# Rules of our own, where no built-in one holds. Every field is one that Azure lists as an alias.
locals {
  # The IP configurations of the interfaces that a virtual machine or a scale set makes for itself.
  # An instance of a scale set can be changed on its own, and has them in two places.
  machine_ips   = "Microsoft.Compute/virtualMachines/networkProfile.networkInterfaceConfigurations[*].ipConfigurations[*]"
  scale_set_ips = "Microsoft.Compute/virtualMachineScaleSets/virtualMachineProfile.networkProfile.networkInterfaceConfigurations[*].ipConfigurations[*]"

  instance_ips = [for profile in ["networkProfileConfiguration", "networkProfile"] :
    "Microsoft.Compute/virtualMachineScaleSets/virtualMachines/${profile}.networkInterfaceConfigurations[*].ipConfigurations[*]"
  ]

  # The mode shows these rules every type of resource, so each must name its own.
  own_rules = [
    # The built-in policy can only audit.
    {
      guardrail = "public_ip"
      type      = "Microsoft.ContainerService/managedClusters"
      when = [
        { field = "Microsoft.ContainerService/managedClusters/apiServerAccessProfile.enablePrivateCluster", notEquals = true },
      ]
    },
    # The built-in policy lets a server through that leaves the setting out, and that one is public.
    # A server inside a subnet of its own has no public access and no such setting.
    {
      guardrail = "public_ip"
      type      = "Microsoft.DBforPostgreSQL/flexibleServers"
      when = [
        { field = "Microsoft.DBforPostgreSQL/flexibleServers/network.publicNetworkAccess", notEquals = "Disabled" },
        { anyOf = [
          { field = "Microsoft.DBforPostgreSQL/flexibleServers/network.delegatedSubnetResourceId", exists = false },
          { field = "Microsoft.DBforPostgreSQL/flexibleServers/network.delegatedSubnetResourceId", equals = "" },
        ] },
      ]
    },
    # Azure OpenAI and its kin. The built-in policy accepts a list of public addresses instead.
    {
      guardrail = "public_ip"
      type      = "Microsoft.CognitiveServices/accounts"
      when = [
        { field = "Microsoft.CognitiveServices/accounts/publicNetworkAccess", notEquals = "Disabled" },
      ]
    },
    # A public address asked for inside a machine or a scale set. A scale set's is no resource of its
    # own, so the list of resource types does not see it.
    {
      guardrail = "public_ip"
      type      = "Microsoft.Compute/virtualMachines"
      when = [
        { count = { field = local.machine_ips, where = { field = "${local.machine_ips}.publicIPAddressConfiguration", exists = true } }, greater = 0 },
      ]
    },
    {
      guardrail = "public_ip"
      type      = "Microsoft.Compute/virtualMachineScaleSets"
      when = [
        { count = { field = local.scale_set_ips, where = { field = "${local.scale_set_ips}.publicIPAddressConfiguration", exists = true } }, greater = 0 },
      ]
    },
    {
      guardrail = "public_ip"
      type      = "Microsoft.Compute/virtualMachineScaleSets/virtualMachines"
      when = [
        { anyOf = [for ips in local.instance_ips : { count = { field = ips, where = { field = "${ips}.publicIPAddressConfiguration", exists = true } }, greater = 0 }] },
      ]
    },
    # The built-in policy lets every request through that says it recovers a deleted vault. Versions of
    # the API before the setting existed could make a public vault without a word of it.
    {
      guardrail = "public_ip"
      type      = "Microsoft.KeyVault/vaults"
      when = [
        { anyOf = [
          { field = "Microsoft.KeyVault/vaults/publicNetworkAccess", notEquals = "Disabled" },
          { value = "[requestContext().apiVersion]", less = "2021-06-01-preview" },
        ] },
      ]
    },
    # The built-in policy skips accounts named cluster* or imageregistry* in groups named aro-*, and
    # a team can choose those names.
    {
      guardrail = "public_storage"
      type      = "Microsoft.Storage/storageAccounts"
      when = [
        { not = { field = "Microsoft.Storage/storageAccounts/allowBlobPublicAccess", equals = "false" } },
      ]
    },
    # Only when it is switched on through Azure Resource Manager. The storage data API is not seen.
    {
      guardrail = "public_storage"
      type      = "Microsoft.Storage/storageAccounts/blobServices"
      when = [
        { field = "Microsoft.Storage/storageAccounts/blobServices/staticWebsite.enabled", equals = true },
      ]
    },
    # Local users sign in to SFTP with a password or an SSH key. The provider reads an account without
    # the first setting as one that has them.
    {
      guardrail = "identity_keys"
      type      = "Microsoft.Storage/storageAccounts"
      when = [
        { anyOf = [
          { field = "Microsoft.Storage/storageAccounts/isLocalUserEnabled", notEquals = false },
          { field = "Microsoft.Storage/storageAccounts/isSftpEnabled", equals = true },
        ] },
      ]
    },
  ]

  # Code that runs as the deploy identity has the pipeline's rights without its checks, so nothing may
  # have it attached. boundary builds these two names. The identity itself has none attached, and is let
  # through whatever its fields hold. No guardrail's exception lifts these rules.
  deploy_identity = "/resourceGroups/factory-${var.boundary.id}/providers/Microsoft.ManagedIdentity/userAssignedIdentities/factory-deploy"
  always = [
    { allOf = [
      { field = "type", notEquals = "Microsoft.ManagedIdentity/userAssignedIdentities" },
      { field = "identity.userAssignedIdentities", containsKey = "[concat('/subscriptions/', subscription().subscriptionId, '${local.deploy_identity}')]" },
    ] },
    # Azure lists no field for the identities attached to an app, so none may be attached. An app's own,
    # SystemAssigned, stays allowed.
    { allOf = [
      { field = "type", in = ["Microsoft.Web/sites", "Microsoft.Web/sites/slots"] },
      { field = "identity.type", contains = "UserAssigned" },
    ] },
    # These name the identities of their machines in a field of another name.
    { allOf = [
      { field = "type", in = ["Microsoft.ServiceFabric/managedClusters", "Microsoft.ServiceFabric/managedClusters/nodeTypes"] },
    ] },
  ]

  own_conditions = concat(
    [for rule in local.own_rules : { allOf = concat([{ field = "type", equals = rule.type }], rule.when) } if var.guardrails[rule.guardrail] == "denied"],
    local.always,
  )
  own_rule = jsonencode({ if = { anyOf = local.own_conditions }, then = { effect = "deny" } })
}

module "definition_name" {
  source = "../../modules/names"

  pattern    = "factory-{resource}"
  name       = var.boundary.id
  max_length = 64
}

# The provider can define a policy on a management group, or on the subscription it is signed in to,
# which is not this one. So the definition sits in the boundary's place. It does nothing there: only
# this subscription has an assignment.
resource "azurerm_policy_definition" "own" {
  name                = module.definition_name.value
  management_group_id = var.boundary.place_id
  display_name        = "Cloud factory guardrails of ${var.boundary.id}"
  policy_type         = "Custom"
  mode                = "All" # Indexed leaves out types without tags or a location, such as blobServices
  policy_rule         = local.own_rule
}

resource "azurerm_subscription_policy_assignment" "own" {
  name                 = "factory-own-rules"
  display_name         = "Cloud factory, own rules: public_ip, public_storage, identity_keys and the deploy identity"
  subscription_id      = local.subscription
  policy_definition_id = azurerm_policy_definition.own.id
  enforce              = true

  depends_on = [time_sleep.placed]
}

# Azure has no deletion protection of its own for what holds a team's data, and a team that takes an item
# out of its spec would delete it. No guardrail's exception lifts this: the README has the way out.
locals {
  # A cluster removes and replaces nodes, which may be plain machines, in a group that it manages. Most groups
  # are managed by nothing, and notContains holds for them: Microsoft's policies for SQL rely on that too.
  keep_rule = jsonencode({
    if = { anyOf = [
      { field = "type", in = [
        "Microsoft.DBforPostgreSQL/flexibleServers",
        "Microsoft.ContainerService/managedClusters",
        "Microsoft.Storage/storageAccounts",
      ] },
      { allOf = [
        { field = "type", equals = "Microsoft.Compute/virtualMachines" },
        { value = "[resourceGroup().managedBy]", notContains = "/providers/Microsoft.ContainerService/managedClusters/" },
      ] },
    ] }
    then = {
      effect  = "denyAction"
      details = { actionNames = ["delete"], cascadeBehaviors = { resourceGroup = "deny" } }
    }
  })

  # Resources of their own, which Terraform deletes before it is refused the server or the account.
  keep_inside_rule = jsonencode({
    if = { field = "type", in = [
      "Microsoft.DBforPostgreSQL/flexibleServers/databases",
      "Microsoft.Storage/storageAccounts/blobServices/containers",
    ] }
    then = {
      effect  = "denyAction"
      details = { actionNames = ["delete"] }
    }
  })
}

module "keep_name" {
  source = "../../modules/names"

  pattern    = "factory-keep-{resource}"
  name       = var.boundary.id
  max_length = 64
}

# A definition of its own, since one has a single effect. The built-in policy has the mode All, and Azure
# lets a whole resource group be deleted past that.
resource "azurerm_policy_definition" "keep" {
  name                = module.keep_name.value
  management_group_id = var.boundary.place_id
  display_name        = "Cloud factory, keep the data of ${var.boundary.id}"
  policy_type         = "Custom"
  mode                = "Indexed"
  policy_rule         = local.keep_rule
}

resource "azurerm_subscription_policy_assignment" "keep" {
  name                 = "factory-keep-data"
  display_name         = "Cloud factory: refuse deleting database servers, machines, clusters and storage accounts"
  subscription_id      = local.subscription
  policy_definition_id = azurerm_policy_definition.keep.id
  enforce              = true

  depends_on = [time_sleep.placed]
}

module "keep_inside_name" {
  source = "../../modules/names"

  pattern    = "factory-keep-inside-{resource}"
  name       = var.boundary.id
  max_length = 64
}

# Apart from the one above, since these have no tags and no location: the mode Indexed leaves them out, and
# cascadeBehaviors needs that mode.
resource "azurerm_policy_definition" "keep_inside" {
  name                = module.keep_inside_name.value
  management_group_id = var.boundary.place_id
  display_name        = "Cloud factory, keep the databases and containers of ${var.boundary.id}"
  policy_type         = "Custom"
  mode                = "All"
  policy_rule         = local.keep_inside_rule
}

resource "azurerm_subscription_policy_assignment" "keep_inside" {
  name                 = "factory-keep-inside"
  display_name         = "Cloud factory: refuse deleting databases and containers inside a server or an account"
  subscription_id      = local.subscription
  policy_definition_id = azurerm_policy_definition.keep_inside.id
  enforce              = true

  depends_on = [time_sleep.placed]
}
