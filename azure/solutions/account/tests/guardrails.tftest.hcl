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
      "resource-group-regions" = "/providers/Microsoft.Authorization/policyDefinitions/e765b5de-1225-4ba3-bd56-1ac6695af988"
      "public-resources"       = "/providers/Microsoft.Authorization/policyDefinitions/6c112d4e-5bc7-47ae-a041-ea2d9dccd749"
      "container-environments" = "/providers/Microsoft.Authorization/policyDefinitions/d074ddf8-01a5-4b5e-a2b8-964aed452c0a"
      "container-instances"    = "/providers/Microsoft.Authorization/policyDefinitions/f5727640-3711-4df4-bce5-3ba3ad4bad85"
      "container-registries"   = "/providers/Microsoft.Authorization/policyDefinitions/0fdf0491-d080-4575-b627-ad0e843cba0f"
      "key-vaults"             = "/providers/Microsoft.Authorization/policyDefinitions/405c5871-3e91-4644-8a63-58e19d68ff5b"
      "search-services"        = "/providers/Microsoft.Authorization/policyDefinitions/ee980b6d-0eca-4501-8d54-f6290fd512c3"
      "synapse-workspaces"     = "/providers/Microsoft.Authorization/policyDefinitions/38d8df46-cf4e-4073-8e03-48c24b29de0d"
      "public-storage"         = "/providers/Microsoft.Authorization/policyDefinitions/4fa4b6c0-31ca-4c0d-b10d-24b96f62a751"
      "storage-keys"           = "/providers/Microsoft.Authorization/policyDefinitions/8c6a50c6-9ffd-4ae7-986f-5fa6111f9a54"
      "tag-app"                = "/providers/Microsoft.Authorization/policyDefinitions/96670d01-0a4d-4649-9c89-2d3abc0a5025"
      "tag-owner"              = "/providers/Microsoft.Authorization/policyDefinitions/96670d01-0a4d-4649-9c89-2d3abc0a5025"
    }
    error_message = "each guardrail must be exactly these built-in policies"
  }

  assert {
    condition     = alltrue([for assignment in azurerm_subscription_policy_assignment.guardrail : assignment.subscription_id == "/subscriptions/33333333-3333-3333-3333-333333333333" && assignment.enforce && length(coalesce(assignment.not_scopes, [])) == 0])
    error_message = "each is enforced on this whole subscription"
  }

  assert {
    condition     = length(distinct([for assignment in azurerm_subscription_policy_assignment.guardrail : assignment.name])) == 13
    error_message = "each assignment needs a name of its own"
  }

  assert {
    condition     = alltrue([for key, assignment in azurerm_subscription_policy_assignment.guardrail : jsondecode(assignment.parameters).effect.value == "Deny" if !startswith(key, "tag-")])
    error_message = "each policy that lets the assignment choose must deny, not audit"
  }

  assert {
    condition     = alltrue([for key in ["regions", "resource-group-regions"] : jsondecode(azurerm_subscription_policy_assignment.guardrail[key].parameters).listOfAllowedLocations.value == ["eastus", "westus3"]])
    error_message = "the two location policies must allow exactly the regions, sorted"
  }

  assert {
    condition     = jsondecode(azurerm_subscription_policy_assignment.guardrail["public-resources"].parameters).listOfResourceTypesNotAllowed.value == ["Microsoft.Network/publicIPAddresses", "Microsoft.Network/publicIPPrefixes", "Microsoft.Network/frontDoors", "Microsoft.Cdn/profiles"]
    error_message = "public addresses, their prefixes and Front Door must be refused"
  }

  assert {
    condition     = jsondecode(azurerm_subscription_policy_assignment.guardrail["tag-app"].parameters) == { tagName = { value = "app" } } && jsondecode(azurerm_subscription_policy_assignment.guardrail["tag-owner"].parameters) == { tagName = { value = "owner" } }
    error_message = "each required tag has its own policy"
  }

  assert {
    condition     = output.enforced_by == { allowed_regions = "cloud", public_ip = "cloud", public_storage = "cloud", identity_keys = "cloud", encryption_at_rest = "cloud", audit_logs = "cloud", required_tags = "pipeline" }
    error_message = "Azure enforces all but required_tags, which it checks on resource groups only"
  }
}

run "own_rules" {

  assert {
    condition     = azurerm_policy_definition.own[0].name == "factory-acme-orders-dev" && azurerm_policy_definition.own[0].management_group_id == "/providers/Microsoft.Management/managementGroups/acme-workloads-nonprod"
    error_message = "the definition belongs to this boundary and sits in its place, above the subscription"
  }

  assert {
    condition     = azurerm_policy_definition.own[0].policy_type == "Custom" && azurerm_policy_definition.own[0].mode == "Indexed" && jsondecode(azurerm_policy_definition.own[0].policy_rule).then == { effect = "deny" }
    error_message = "the rules deny"
  }

  assert {
    condition     = length(azurerm_subscription_policy_assignment.own) == 1 && azurerm_subscription_policy_assignment.own[0].policy_definition_id == azurerm_policy_definition.own[0].id && azurerm_subscription_policy_assignment.own[0].subscription_id == "/subscriptions/33333333-3333-3333-3333-333333333333" && azurerm_subscription_policy_assignment.own[0].enforce
    error_message = "the definition is assigned to this subscription"
  }

  assert {
    condition = [for rule in jsondecode(azurerm_policy_definition.own[0].policy_rule).if.anyOf : rule.allOf[0].equals] == [
      "Microsoft.ContainerService/managedClusters",
      "Microsoft.DBforPostgreSQL/flexibleServers",
      "Microsoft.CognitiveServices/accounts",
      "Microsoft.Compute/virtualMachines",
      "Microsoft.Compute/virtualMachineScaleSets",
      "Microsoft.Storage/storageAccounts",
    ]
    error_message = "one rule for each of these types"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own[0].policy_rule).if.anyOf[0]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.ContainerService/managedClusters" }], [{ field = "Microsoft.ContainerService/managedClusters/apiServerAccessProfile.enablePrivateCluster", notEquals = true }]) })
    error_message = "the rule for Microsoft.ContainerService/managedClusters must be exactly this"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own[0].policy_rule).if.anyOf[1]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.DBforPostgreSQL/flexibleServers" }], [{ field = "Microsoft.DBforPostgreSQL/flexibleServers/network.publicNetworkAccess", notEquals = "Disabled" }, { anyOf = [{ field = "Microsoft.DBforPostgreSQL/flexibleServers/network.delegatedSubnetResourceId", exists = false }, { field = "Microsoft.DBforPostgreSQL/flexibleServers/network.delegatedSubnetResourceId", equals = "" }] }]) })
    error_message = "the rule for Microsoft.DBforPostgreSQL/flexibleServers must be exactly this"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own[0].policy_rule).if.anyOf[2]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.CognitiveServices/accounts" }], [{ field = "Microsoft.CognitiveServices/accounts/publicNetworkAccess", notEquals = "Disabled" }]) })
    error_message = "the rule for Microsoft.CognitiveServices/accounts must be exactly this"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own[0].policy_rule).if.anyOf[3]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.Compute/virtualMachines" }], [{ count = { field = "Microsoft.Compute/virtualMachines/networkProfile.networkInterfaceConfigurations[*].ipConfigurations[*]", where = { field = "Microsoft.Compute/virtualMachines/networkProfile.networkInterfaceConfigurations[*].ipConfigurations[*].publicIPAddressConfiguration", exists = true } }, greater = 0 }]) })
    error_message = "the rule for Microsoft.Compute/virtualMachines must be exactly this"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own[0].policy_rule).if.anyOf[4]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.Compute/virtualMachineScaleSets" }], [{ count = { field = "Microsoft.Compute/virtualMachineScaleSets/virtualMachineProfile.networkProfile.networkInterfaceConfigurations[*].ipConfigurations[*]", where = { field = "Microsoft.Compute/virtualMachineScaleSets/virtualMachineProfile.networkProfile.networkInterfaceConfigurations[*].ipConfigurations[*].publicIPAddressConfiguration", exists = true } }, greater = 0 }]) })
    error_message = "the rule for Microsoft.Compute/virtualMachineScaleSets must be exactly this"
  }

  assert {
    condition     = jsonencode(jsondecode(azurerm_policy_definition.own[0].policy_rule).if.anyOf[5]) == jsonencode({ allOf = concat([{ field = "type", equals = "Microsoft.Storage/storageAccounts" }], [{ not = { field = "Microsoft.Storage/storageAccounts/allowBlobPublicAccess", equals = "false" } }]) })
    error_message = "the rule for Microsoft.Storage/storageAccounts must be exactly this"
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
    condition     = length(setintersection(keys(azurerm_subscription_policy_assignment.guardrail), ["public-resources", "container-environments", "container-instances", "container-registries", "key-vaults", "search-services", "synapse-workspaces"])) == 0 && output.enforced_by.public_ip == "pipeline"
    error_message = "an exception lifts every public_ip policy and its claim"
  }

  assert {
    condition     = length(azurerm_subscription_policy_assignment.guardrail) == 6 && [for rule in jsondecode(azurerm_policy_definition.own[0].policy_rule).if.anyOf : rule.allOf[0].equals] == ["Microsoft.Storage/storageAccounts"] && output.enforced_by.public_storage == "cloud"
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
    condition     = length(jsondecode(azurerm_policy_definition.own[0].policy_rule).if.anyOf) == 5 && !strcontains(azurerm_policy_definition.own[0].policy_rule, "Microsoft.Storage") && output.enforced_by.public_ip == "cloud"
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
    condition     = !contains(keys(azurerm_subscription_policy_assignment.guardrail), "storage-keys") && contains(keys(azurerm_subscription_policy_assignment.guardrail), "public-storage") && output.enforced_by.identity_keys == "pipeline"
    error_message = "an exception lifts the shared key policy and its claim"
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
    condition     = toset(keys(azurerm_subscription_policy_assignment.guardrail)) == toset(["regions", "resource-group-regions"]) && length(azurerm_policy_definition.own) == 0 && length(azurerm_subscription_policy_assignment.own) == 0
    error_message = "only the regions are always restricted"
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
    condition     = length(azurerm_policy_definition.own[0].name) == 64 && azurerm_subscription.this[0].subscription_name == "acme-a-rather-long-application-name-for-orders-in-development-eu"
    error_message = "the longest boundary ID the factory allows must work"
  }
}
