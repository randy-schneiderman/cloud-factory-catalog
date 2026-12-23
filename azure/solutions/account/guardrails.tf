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

      # Load balancers, gateways and virtual machines are public only through a public IP address.
      # Front Door needs none of ours, and can bring the internet to a private service.
      public-resources = {
        guardrail  = "public_ip"
        title      = "Not allowed resource types"
        definition = "6c112d4e-5bc7-47ae-a041-ea2d9dccd749"
        parameters = merge(local.deny, { listOfResourceTypesNotAllowed = { value = [
          "Microsoft.Network/publicIPAddresses",
          "Microsoft.Network/publicIPPrefixes",
          "Microsoft.Network/frontDoors",
          "Microsoft.Cdn/profiles",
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
      key-vaults = {
        guardrail  = "public_ip"
        title      = "Azure Key Vault should disable public network access"
        definition = "405c5871-3e91-4644-8a63-58e19d68ff5b"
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
  machine_ips   = "Microsoft.Compute/virtualMachines/networkProfile.networkInterfaceConfigurations[*].ipConfigurations[*]"
  scale_set_ips = "Microsoft.Compute/virtualMachineScaleSets/virtualMachineProfile.networkProfile.networkInterfaceConfigurations[*].ipConfigurations[*]"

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
    # The built-in policy skips accounts named cluster* or imageregistry* in groups named aro-*, and
    # a team can choose those names.
    {
      guardrail = "public_storage"
      type      = "Microsoft.Storage/storageAccounts"
      when = [
        { not = { field = "Microsoft.Storage/storageAccounts/allowBlobPublicAccess", equals = "false" } },
      ]
    },
  ]

  own_conditions = [for rule in local.own_rules : { allOf = concat([{ field = "type", equals = rule.type }], rule.when) } if var.guardrails[rule.guardrail] == "denied"]
  own_rule       = jsonencode({ if = { anyOf = local.own_conditions }, then = { effect = "deny" } })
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
  count = length(local.own_conditions) > 0 ? 1 : 0

  name                = module.definition_name.value
  management_group_id = var.boundary.place_id
  display_name        = "Cloud factory guardrails of ${var.boundary.id}"
  policy_type         = "Custom"
  mode                = "Indexed"
  policy_rule         = local.own_rule
}

resource "azurerm_subscription_policy_assignment" "own" {
  count = length(local.own_conditions) > 0 ? 1 : 0

  name                 = "factory-own-rules"
  display_name         = "Cloud factory, public_ip and public_storage: rules without a built-in policy"
  subscription_id      = local.subscription
  policy_definition_id = azurerm_policy_definition.own[0].id
  enforce              = true

  depends_on = [time_sleep.placed]
}
