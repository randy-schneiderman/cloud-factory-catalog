# Each guardrail: which policies, with which values, and what is claimed for it.

mock_provider "azurerm" {
  source = "../../mocks"
}

mock_provider "time" {}

variables {
  boundary = {
    id          = "acme-orders-dev"
    app         = "orders"
    env         = "dev"
    region      = "eastus"
    place       = "workloads/nonprod"
    place_id    = "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
    existing_id = null
    email       = null
  }
  access = []
  org = {
    root_id    = "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000000"
    billing_id = "/providers/Microsoft.Billing/billingAccounts/1234567/enrollmentAccounts/7654321"
  }
  guardrails = {
    allowed_regions    = ["westus3", "eastus"]
    public_ip          = "denied"
    public_storage     = "denied"
    identity_keys      = "denied"
    encryption_at_rest = "required"
    audit_logs         = "central"
    required_tags      = ["app", "owner"]
  }
  log_destination = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/audit/providers/Microsoft.Storage/storageAccounts/acmeauditlogs"
  tags            = { app = "orders", owner = "team-orders", environment = "dev", cost_center = "cc-1" }
  network         = null
}

run "policies" {

  assert {
    condition = { for key, assignment in azurerm_subscription_policy_assignment.guardrail : key => assignment.policy_definition_id } == {
      "regions"                = "/providers/Microsoft.Authorization/policyDefinitions/e56962a6-4747-49cd-b67b-bf8b01975c4c"
      "cosmos-regions"         = "/providers/Microsoft.Authorization/policyDefinitions/0473574d-2d43-4217-aefe-941fcdf7e684"
      "resource-group-regions" = "/providers/Microsoft.Authorization/policyDefinitions/e765b5de-1225-4ba3-bd56-1ac6695af988"
      "public-resources"       = "/providers/Microsoft.Authorization/policyDefinitions/6c112d4e-5bc7-47ae-a041-ea2d9dccd749"
      "container-environments" = "/providers/Microsoft.Authorization/policyDefinitions/d074ddf8-01a5-4b5e-a2b8-964aed452c0a"
      "container-instances"    = "/providers/Microsoft.Authorization/policyDefinitions/f5727640-3711-4df4-bce5-3ba3ad4bad85"
      "container-registries"   = "/providers/Microsoft.Authorization/policyDefinitions/0fdf0491-d080-4575-b627-ad0e843cba0f"
      "search-services"        = "/providers/Microsoft.Authorization/policyDefinitions/ee980b6d-0eca-4501-8d54-f6290fd512c3"
      "synapse-workspaces"     = "/providers/Microsoft.Authorization/policyDefinitions/38d8df46-cf4e-4073-8e03-48c24b29de0d"
      "app-service-apps"       = "/providers/Microsoft.Authorization/policyDefinitions/1b5ef780-c53c-4a64-87f3-bb9c8c8094ba"
      "app-service-app-slots"  = "/providers/Microsoft.Authorization/policyDefinitions/701a595d-38fb-4a66-ae6d-fb3735217622"
      "function-apps"          = "/providers/Microsoft.Authorization/policyDefinitions/969ac98b-88a8-449f-883c-2e9adb123127"
      "function-app-slots"     = "/providers/Microsoft.Authorization/policyDefinitions/11c82d0c-db9f-4d7b-97c5-f3f9aa957da2"
      "public-storage"         = "/providers/Microsoft.Authorization/policyDefinitions/4fa4b6c0-31ca-4c0d-b10d-24b96f62a751"
      "storage-keys"           = "/providers/Microsoft.Authorization/policyDefinitions/8c6a50c6-9ffd-4ae7-986f-5fa6111f9a54"
      "tag-app"                = "/providers/Microsoft.Authorization/policyDefinitions/96670d01-0a4d-4649-9c89-2d3abc0a5025"
      "tag-owner"              = "/providers/Microsoft.Authorization/policyDefinitions/96670d01-0a4d-4649-9c89-2d3abc0a5025"
    }
    error_message = "each guardrail must be exactly these built-in policies"
  }

  assert {
    condition     = alltrue([for assignment in azurerm_subscription_policy_assignment.guardrail : assignment.subscription_id == "/subscriptions/33333333-3333-3333-3333-333333333333" && assignment.enforce && length(coalesce(assignment.not_scopes, [])) == 0 && length(coalesce(assignment.resource_selectors, [])) == 0 && length(coalesce(assignment.overrides, [])) == 0])
    error_message = "each is enforced on this whole subscription"
  }

  assert {
    condition     = length(distinct([for assignment in azurerm_subscription_policy_assignment.guardrail : assignment.name])) == 17
    error_message = "each assignment needs a name of its own"
  }

  assert {
    condition     = alltrue([for key, assignment in azurerm_subscription_policy_assignment.guardrail : jsondecode(assignment.parameters)[key == "cosmos-regions" ? "policyEffect" : "effect"].value == "Deny" if !startswith(key, "tag-")])
    error_message = "each policy that lets the assignment choose must deny, not audit"
  }

  assert {
    condition     = alltrue([for key in ["regions", "resource-group-regions", "cosmos-regions"] : jsondecode(azurerm_subscription_policy_assignment.guardrail[key].parameters).listOfAllowedLocations.value == ["eastus", "westus3"]])
    error_message = "the three location policies must allow exactly the regions, sorted"
  }

  assert {
    condition     = jsondecode(azurerm_subscription_policy_assignment.guardrail["public-resources"].parameters).listOfResourceTypesNotAllowed.value == ["Microsoft.Network/publicIPAddresses", "Microsoft.Network/publicIPPrefixes", "Microsoft.Network/frontDoors", "Microsoft.Cdn/profiles", "Microsoft.Network/virtualWans", "Microsoft.Network/virtualHubs", "Microsoft.Network/vpnGateways", "Microsoft.Network/p2sVpnGateways", "Microsoft.Network/networkVirtualAppliances", "Microsoft.Network/azureFirewalls", "Microsoft.ApiManagement/service", "Microsoft.Web/staticSites"]
    error_message = "public addresses, and what gets one that Azure manages, must be refused"
  }

  assert {
    condition     = jsondecode(azurerm_subscription_policy_assignment.guardrail["tag-app"].parameters) == { tagName = { value = "app" } } && jsondecode(azurerm_subscription_policy_assignment.guardrail["tag-owner"].parameters) == { tagName = { value = "owner" } }
    error_message = "each required tag has its own policy"
  }

  assert {
    condition     = output.enforced_by == { allowed_regions = "cloud", public_ip = "cloud", public_storage = "pipeline", identity_keys = "cloud", encryption_at_rest = "cloud", audit_logs = "cloud", required_tags = "pipeline" }
    error_message = "Azure enforces all but required_tags, which it checks on resource groups only, and public_storage, as a static website can be switched on where Azure Policy does not see it"
  }
}

run "own_rules" {

  assert {
    condition     = azurerm_policy_definition.own.name == "factory-acme-orders-dev" && azurerm_policy_definition.own.management_group_id == "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
    error_message = "the definition belongs to this boundary and sits in its place, above the subscription"
  }

  assert {
    condition     = azurerm_policy_definition.own.policy_type == "Custom" && azurerm_policy_definition.own.mode == "All" && jsondecode(azurerm_policy_definition.own.policy_rule).then == { effect = "deny" }
    error_message = "the rules deny"
  }

  assert {
    condition     = azurerm_subscription_policy_assignment.own.policy_definition_id == azurerm_policy_definition.own.id && azurerm_subscription_policy_assignment.own.subscription_id == "/subscriptions/33333333-3333-3333-3333-333333333333" && azurerm_subscription_policy_assignment.own.enforce && length(coalesce(azurerm_subscription_policy_assignment.own.not_scopes, [])) == 0 && length(coalesce(azurerm_subscription_policy_assignment.own.resource_selectors, [])) == 0 && length(coalesce(azurerm_subscription_policy_assignment.own.overrides, [])) == 0
    error_message = "the definition is assigned to this whole subscription"
  }

  assert {
    condition = [for rule in slice(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf, 0, length(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf) - 3) : rule.allOf[0].equals] == [
      "Microsoft.ContainerService/managedClusters",
      "Microsoft.DBforPostgreSQL/flexibleServers",
      "Microsoft.CognitiveServices/accounts",
      "Microsoft.Compute/virtualMachines",
      "Microsoft.Compute/virtualMachineScaleSets",
      "Microsoft.Compute/virtualMachineScaleSets/virtualMachines",
      "Microsoft.KeyVault/vaults",
      "Microsoft.Storage/storageAccounts",
      "Microsoft.Storage/storageAccounts/blobServices",
      "Microsoft.Storage/storageAccounts",
    ]
    error_message = "these rules, each for one type of resource only, since the mode All shows them every resource"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf[0]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.ContainerService/managedClusters" }], [{ field = "Microsoft.ContainerService/managedClusters/apiServerAccessProfile.enablePrivateCluster", notEquals = true }]) })
    error_message = "rule 0, for Microsoft.ContainerService/managedClusters, must be exactly this"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf[1]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.DBforPostgreSQL/flexibleServers" }], [{ field = "Microsoft.DBforPostgreSQL/flexibleServers/network.publicNetworkAccess", notEquals = "Disabled" }, { anyOf = [{ field = "Microsoft.DBforPostgreSQL/flexibleServers/network.delegatedSubnetResourceId", exists = false }, { field = "Microsoft.DBforPostgreSQL/flexibleServers/network.delegatedSubnetResourceId", equals = "" }] }]) })
    error_message = "rule 1, for Microsoft.DBforPostgreSQL/flexibleServers, must be exactly this"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf[2]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.CognitiveServices/accounts" }], [{ field = "Microsoft.CognitiveServices/accounts/publicNetworkAccess", notEquals = "Disabled" }]) })
    error_message = "rule 2, for Microsoft.CognitiveServices/accounts, must be exactly this"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf[3]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.Compute/virtualMachines" }], [{ count = { field = "Microsoft.Compute/virtualMachines/networkProfile.networkInterfaceConfigurations[*].ipConfigurations[*]", where = { field = "Microsoft.Compute/virtualMachines/networkProfile.networkInterfaceConfigurations[*].ipConfigurations[*].publicIPAddressConfiguration", exists = true } }, greater = 0 }]) })
    error_message = "rule 3, for Microsoft.Compute/virtualMachines, must be exactly this"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf[4]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.Compute/virtualMachineScaleSets" }], [{ count = { field = "Microsoft.Compute/virtualMachineScaleSets/virtualMachineProfile.networkProfile.networkInterfaceConfigurations[*].ipConfigurations[*]", where = { field = "Microsoft.Compute/virtualMachineScaleSets/virtualMachineProfile.networkProfile.networkInterfaceConfigurations[*].ipConfigurations[*].publicIPAddressConfiguration", exists = true } }, greater = 0 }]) })
    error_message = "rule 4, for Microsoft.Compute/virtualMachineScaleSets, must be exactly this"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf[5]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.Compute/virtualMachineScaleSets/virtualMachines" }], [{ anyOf = [{ count = { field = "Microsoft.Compute/virtualMachineScaleSets/virtualMachines/networkProfileConfiguration.networkInterfaceConfigurations[*].ipConfigurations[*]", where = { field = "Microsoft.Compute/virtualMachineScaleSets/virtualMachines/networkProfileConfiguration.networkInterfaceConfigurations[*].ipConfigurations[*].publicIPAddressConfiguration", exists = true } }, greater = 0 }, { count = { field = "Microsoft.Compute/virtualMachineScaleSets/virtualMachines/networkProfile.networkInterfaceConfigurations[*].ipConfigurations[*]", where = { field = "Microsoft.Compute/virtualMachineScaleSets/virtualMachines/networkProfile.networkInterfaceConfigurations[*].ipConfigurations[*].publicIPAddressConfiguration", exists = true } }, greater = 0 }] }]) })
    error_message = "rule 5, for Microsoft.Compute/virtualMachineScaleSets/virtualMachines, must be exactly this"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf[6]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.KeyVault/vaults" }], [{ anyOf = [{ field = "Microsoft.KeyVault/vaults/publicNetworkAccess", notEquals = "Disabled" }, { value = "[requestContext().apiVersion]", less = "2021-06-01-preview" }] }]) })
    error_message = "rule 6, for Microsoft.KeyVault/vaults, must be exactly this"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf[7]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.Storage/storageAccounts" }], [{ not = { field = "Microsoft.Storage/storageAccounts/allowBlobPublicAccess", equals = "false" } }]) })
    error_message = "rule 7, for Microsoft.Storage/storageAccounts, must be exactly this"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf[8]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.Storage/storageAccounts/blobServices" }], [{ field = "Microsoft.Storage/storageAccounts/blobServices/staticWebsite.enabled", equals = true }]) })
    error_message = "rule 8, for Microsoft.Storage/storageAccounts/blobServices, must be exactly this"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf[9]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.Storage/storageAccounts" }], [{ anyOf = [{ field = "Microsoft.Storage/storageAccounts/isLocalUserEnabled", notEquals = false }, { field = "Microsoft.Storage/storageAccounts/isSftpEnabled", equals = true }] }]) })
    error_message = "rule 9, for Microsoft.Storage/storageAccounts, must be exactly this"
  }
}

# boundary builds these two names. Every other run with an exception keeps these rules too.
run "deploy_identity" {

  assert {
    condition     = jsonencode(reverse(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf)[2]) == jsonencode({ allOf = [{ field = "type", notEquals = "Microsoft.ManagedIdentity/userAssignedIdentities" }, { field = "identity.userAssignedIdentities", containsKey = "[concat('/subscriptions/', subscription().subscriptionId, '/resourceGroups/factory-acme-orders-dev/providers/Microsoft.ManagedIdentity/userAssignedIdentities/factory-deploy')]" }] })
    error_message = "nothing may run as the identity that boundary makes, and the identity itself is let through"
  }

  assert {
    condition     = jsonencode(reverse(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf)[1]) == jsonencode({ allOf = [{ field = "type", in = ["Microsoft.Web/sites", "Microsoft.Web/sites/slots"] }, { field = "identity.type", contains = "UserAssigned" }] })
    error_message = "App Service apps and slots may have no attached identity, and may have one of their own"
  }

  assert {
    condition     = jsonencode(reverse(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf)[0]) == jsonencode({ allOf = [{ field = "type", in = ["Microsoft.ServiceFabric/managedClusters", "Microsoft.ServiceFabric/managedClusters/nodeTypes"] }] })
    error_message = "Service Fabric managed clusters must be refused"
  }
}

run "keep_data" {

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.keep.policy_rule)) == jsonencode({ if = { anyOf = [{ field = "type", in = ["Microsoft.DBforPostgreSQL/flexibleServers", "Microsoft.ContainerService/managedClusters", "Microsoft.Storage/storageAccounts"] }, { allOf = [{ field = "type", equals = "Microsoft.Compute/virtualMachines" }, { value = "[resourceGroup().managedBy]", notContains = "/providers/Microsoft.ContainerService/managedClusters/" }] }] }, then = { effect = "denyAction", details = { actionNames = ["delete"], cascadeBehaviors = { resourceGroup = "deny" } } } })
    error_message = "deleting what holds data must be refused, also through its resource group, and only the machines of a cluster are left out"
  }

  assert {
    condition     = azurerm_policy_definition.keep.mode == "Indexed" && azurerm_policy_definition.keep.policy_type == "Custom"
    error_message = "only with the mode Indexed does it hold when a resource group is deleted"
  }

  assert {
    condition     = azurerm_policy_definition.keep.name == "factory-keep-acme-orders-dev" && azurerm_policy_definition.keep.management_group_id == "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
    error_message = "the definition belongs to this boundary and sits in its place, above the subscription"
  }

  assert {
    condition     = azurerm_subscription_policy_assignment.keep.name == "factory-keep-data" && azurerm_subscription_policy_assignment.keep.policy_definition_id == azurerm_policy_definition.keep.id && azurerm_subscription_policy_assignment.keep.subscription_id == "/subscriptions/33333333-3333-3333-3333-333333333333" && azurerm_subscription_policy_assignment.keep.enforce && length(coalesce(azurerm_subscription_policy_assignment.keep.not_scopes, [])) == 0 && length(coalesce(azurerm_subscription_policy_assignment.keep.resource_selectors, [])) == 0 && length(coalesce(azurerm_subscription_policy_assignment.keep.overrides, [])) == 0
    error_message = "the definition is assigned to this whole subscription"
  }
}

run "keep_inside" {

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.keep_inside.policy_rule)) == jsonencode({ if = { field = "type", in = ["Microsoft.DBforPostgreSQL/flexibleServers/databases", "Microsoft.Storage/storageAccounts/blobServices/containers"] }, then = { effect = "denyAction", details = { actionNames = ["delete"] } } })
    error_message = "deleting a database or a container must be refused too: Terraform deletes them before the server or the account"
  }

  assert {
    condition     = azurerm_policy_definition.keep_inside.mode == "All" && azurerm_policy_definition.keep_inside.policy_type == "Custom"
    error_message = "the mode Indexed leaves out types without tags or a location, such as these"
  }

  assert {
    condition     = azurerm_policy_definition.keep_inside.name == "factory-keep-inside-acme-orders-dev" && azurerm_policy_definition.keep_inside.management_group_id == "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
    error_message = "the definition belongs to this boundary and sits in its place, above the subscription"
  }

  assert {
    condition     = azurerm_subscription_policy_assignment.keep_inside.name == "factory-keep-inside" && azurerm_subscription_policy_assignment.keep_inside.policy_definition_id == azurerm_policy_definition.keep_inside.id && azurerm_subscription_policy_assignment.keep_inside.subscription_id == "/subscriptions/33333333-3333-3333-3333-333333333333" && azurerm_subscription_policy_assignment.keep_inside.enforce && length(coalesce(azurerm_subscription_policy_assignment.keep_inside.not_scopes, [])) == 0 && length(coalesce(azurerm_subscription_policy_assignment.keep_inside.resource_selectors, [])) == 0 && length(coalesce(azurerm_subscription_policy_assignment.keep_inside.overrides, [])) == 0
    error_message = "the definition is assigned to this whole subscription"
  }
}

# On the state of the run before, so this fails if a change is ignored.
run "regions_changed" {

  variables {
    guardrails = {
      allowed_regions    = ["northeurope"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app", "owner"]
    }
  }

  assert {
    condition     = alltrue([for key in ["regions", "resource-group-regions", "cosmos-regions"] : jsondecode(azurerm_subscription_policy_assignment.guardrail[key].parameters).listOfAllowedLocations.value == ["northeurope"]])
    error_message = "a change of regions must reach the policies that are there"
  }

  assert {
    condition     = length(azurerm_subscription_policy_assignment.guardrail) == 17
    error_message = "and no policy may go"
  }
}

run "exception_public_ip" {

  variables {
    guardrails = {
      allowed_regions    = ["eastus"]
      public_ip          = "allowed"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app", "owner"]
    }
  }

  assert {
    condition     = length(setintersection(keys(azurerm_subscription_policy_assignment.guardrail), ["public-resources", "container-environments", "container-instances", "container-registries", "search-services", "synapse-workspaces", "app-service-apps", "app-service-app-slots", "function-apps", "function-app-slots"])) == 0 && output.enforced_by.public_ip == "pipeline"
    error_message = "an exception lifts every public_ip policy and its claim"
  }

  assert {
    condition     = length(azurerm_subscription_policy_assignment.guardrail) == 7 && [for rule in slice(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf, 0, length(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf) - 3) : rule.allOf[0].equals] == ["Microsoft.Storage/storageAccounts", "Microsoft.Storage/storageAccounts/blobServices", "Microsoft.Storage/storageAccounts"] && output.enforced_by.identity_keys == "cloud"
    error_message = "and leaves the others"
  }
}

run "exception_public_storage" {

  variables {
    guardrails = {
      allowed_regions    = ["eastus"]
      public_ip          = "denied"
      public_storage     = "allowed"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app"]
    }
  }

  assert {
    condition     = !contains(keys(azurerm_subscription_policy_assignment.guardrail), "public-storage") && output.enforced_by.public_storage == "pipeline"
    error_message = "an exception lifts the storage policy and its claim"
  }

  assert {
    condition     = length(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf) == 11 && !strcontains(azurerm_policy_definition.own.policy_rule, "allowBlobPublicAccess") && !strcontains(azurerm_policy_definition.own.policy_rule, "staticWebsite") && output.enforced_by.public_ip == "cloud"
    error_message = "and leaves public_ip"
  }
}

run "exception_identity_keys" {

  variables {
    guardrails = {
      allowed_regions    = ["eastus"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "allowed"
      encryption_at_rest = "required"
      audit_logs         = "central"
      required_tags      = ["app"]
    }
  }

  assert {
    condition     = !contains(keys(azurerm_subscription_policy_assignment.guardrail), "storage-keys") && contains(keys(azurerm_subscription_policy_assignment.guardrail), "public-storage") && output.enforced_by.identity_keys == "pipeline" && !strcontains(azurerm_policy_definition.own.policy_rule, "isLocalUserEnabled") && !strcontains(azurerm_policy_definition.own.policy_rule, "isSftpEnabled")
    error_message = "an exception lifts the shared key policy, the rule for local users and its claim"
  }
}

run "nothing_restricted" {

  variables {
    guardrails = {
      allowed_regions    = ["eastus"]
      public_ip          = "allowed"
      public_storage     = "allowed"
      identity_keys      = "allowed"
      encryption_at_rest = "optional"
      audit_logs         = "local"
      required_tags      = []
    }
    log_destination = null
  }

  assert {
    condition     = jsondecode(azurerm_policy_definition.keep_inside.policy_rule).then.effect == "denyAction" && length(jsondecode(azurerm_policy_definition.keep_inside.policy_rule).if.in) == 2 && azurerm_subscription_policy_assignment.keep_inside.enforce
    error_message = "no exception may lift the rule that keeps databases and containers"
  }

  assert {
    condition     = jsondecode(azurerm_policy_definition.keep.policy_rule).then.effect == "denyAction" && length(jsondecode(azurerm_policy_definition.keep.policy_rule).if.anyOf) == 2 && azurerm_subscription_policy_assignment.keep.enforce
    error_message = "no exception may lift the rule that keeps data"
  }

  assert {
    condition     = toset(keys(azurerm_subscription_policy_assignment.guardrail)) == toset(["regions", "resource-group-regions", "cosmos-regions"]) && length(jsondecode(azurerm_policy_definition.own.policy_rule).if.anyOf) == 3 && strcontains(azurerm_policy_definition.own.policy_rule, "factory-deploy") && strcontains(azurerm_policy_definition.own.policy_rule, "identity.type") && strcontains(azurerm_policy_definition.own.policy_rule, "Microsoft.ServiceFabric")
    error_message = "only the regions and attaching the deploy identity are always restricted"
  }

  assert {
    condition     = output.enforced_by == { allowed_regions = "cloud", public_ip = "pipeline", public_storage = "pipeline", identity_keys = "pipeline", encryption_at_rest = "pipeline", audit_logs = "pipeline", required_tags = "pipeline" }
    error_message = "a value that restricts nothing is pipeline"
  }
}

run "long_id" {
  state_key = "long_id"

  variables {
    boundary = {
      id          = "acme-a-rather-long-application-name-for-orders-in-development-eu"
      app         = "orders"
      env         = "dev"
      region      = "eastus"
      place       = "workloads/nonprod"
      place_id    = "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
      existing_id = null
      email       = null
    }
  }

  assert {
    condition     = length(azurerm_policy_definition.own.name) == 64 && length(azurerm_policy_definition.keep.name) == 64 && length(azurerm_policy_definition.keep_inside.name) == 64 && azurerm_subscription.this[0].subscription_name == "acme-a-rather-long-application-name-for-orders-in-development-eu"
    error_message = "the longest boundary ID the factory allows must work"
  }
}
