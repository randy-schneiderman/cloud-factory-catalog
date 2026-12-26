mock_provider "azurerm" {
  source = "../../mocks"
}

mock_provider "time" {}

# Not the values in the mocks, which every identity and role definition has: a mix-up must not pass.
override_resource {
  target = azurerm_user_assigned_identity.deploy
  values = {
    id           = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/factory-acme-orders-dev/providers/Microsoft.ManagedIdentity/userAssignedIdentities/factory-deploy"
    client_id    = "13131313-1313-1313-1313-131313131313"
    principal_id = "12121212-1212-1212-1212-121212121212"
    tenant_id    = "14141414-1414-1414-1414-141414141414"
  }
}

override_resource {
  target = azurerm_role_definition.deploy
  values = {
    id                          = "/subscriptions/33333333-3333-3333-3333-333333333333/providers/Microsoft.Authorization/roleDefinitions/11111111-aaaa-aaaa-aaaa-111111111111|/subscriptions/33333333-3333-3333-3333-333333333333"
    role_definition_id          = "11111111-aaaa-aaaa-aaaa-111111111111"
    role_definition_resource_id = "/subscriptions/33333333-3333-3333-3333-333333333333/providers/Microsoft.Authorization/roleDefinitions/11111111-aaaa-aaaa-aaaa-111111111111"
  }
}

override_resource {
  target = azurerm_role_definition.subnet_join
  values = {
    id                          = "/subscriptions/33333333-3333-3333-3333-333333333333/providers/Microsoft.Authorization/roleDefinitions/22222222-aaaa-aaaa-aaaa-222222222222|/subscriptions/33333333-3333-3333-3333-333333333333"
    role_definition_id          = "22222222-aaaa-aaaa-aaaa-222222222222"
    role_definition_resource_id = "/subscriptions/33333333-3333-3333-3333-333333333333/providers/Microsoft.Authorization/roleDefinitions/22222222-aaaa-aaaa-aaaa-222222222222"
  }
}

override_resource {
  target = azurerm_role_definition.search_index
  values = {
    id                          = "/subscriptions/33333333-3333-3333-3333-333333333333/providers/Microsoft.Authorization/roleDefinitions/55555555-aaaa-aaaa-aaaa-555555555555|/subscriptions/33333333-3333-3333-3333-333333333333"
    role_definition_id          = "55555555-aaaa-aaaa-aaaa-555555555555"
    role_definition_resource_id = "/subscriptions/33333333-3333-3333-3333-333333333333/providers/Microsoft.Authorization/roleDefinitions/55555555-aaaa-aaaa-aaaa-555555555555"
  }
}

override_resource {
  target = azurerm_resource_group.factory
  values = { id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/factory-acme-orders-dev" }
}

override_resource {
  target = azurerm_storage_account.state
  values = { id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/factory-acme-orders-dev/providers/Microsoft.Storage/storageAccounts/acmeordersdev6c353f" }
}

variables {
  boundary = {
    id       = "acme-orders-dev"
    app      = "orders"
    env      = "dev"
    region   = "eastus"
    place    = "workloads/nonprod"
    cloud_id = "33333333-3333-3333-3333-333333333333"
  }
  deploy_subject = "repo:acme@1234567/orders@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted"
  guardrails = {
    allowed_regions    = ["eastus"]
    public_ip          = "denied"
    public_storage     = "denied"
    identity_keys      = "denied"
    encryption_at_rest = "required"
    audit_logs         = "central"
    required_tags      = ["app", "owner", "environment", "cost_center"]
  }
  log_destination = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/audit/providers/Microsoft.Storage/storageAccounts/acmeauditlogs"
  tags            = { app = "orders", owner = "team-orders", environment = "dev", cost_center = "cc-1" }
  network = {
    id      = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev"
    subnets = ["/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/apps"]
  }
  state_bucket = "acmeordersdev6c353f"
}

run "outputs" {
  assert {
    condition     = output.state == { storage_account = "acmeordersdev6c353f", bucket = "tfstate", prefix = "apps/", resource_group = "factory-acme-orders-dev" }
    error_message = "state must name the container, its account and its group"
  }

  assert {
    condition     = output.deploy_identity == { deploy_as = "13131313-1313-1313-1313-131313131313", auth = "oidc", tenant_id = "14141414-1414-1414-1414-141414141414" }
    error_message = "the pipeline signs in with the client ID, not another ID"
  }
}

run "trust" {
  assert {
    condition     = azurerm_federated_identity_credential.github.subject == var.deploy_subject
    error_message = "only the one subject may sign in, in full"
  }

  assert {
    condition     = azurerm_federated_identity_credential.github.issuer == "https://token.actions.githubusercontent.com"
    error_message = "only GitHub's tokens may be accepted"
  }

  assert {
    condition     = azurerm_federated_identity_credential.github.audience == tolist(["api://AzureADTokenExchange"])
    error_message = "only a token made for Azure may be accepted"
  }

  assert {
    condition     = azurerm_federated_identity_credential.github.user_assigned_identity_id == azurerm_user_assigned_identity.deploy.id
    error_message = "the trust must be on the deploy identity"
  }
}

run "state" {
  assert {
    condition     = azurerm_storage_account.state.name == "acmeordersdev6c353f" && azurerm_storage_account.state.location == "eastus" && azurerm_storage_account.state.resource_group_name == "factory-acme-orders-dev"
    error_message = "the account must have the given name, in the boundary's region and the factory's group"
  }

  assert {
    condition     = azurerm_storage_account.state.shared_access_key_enabled == false && azurerm_storage_account.state.default_to_oauth_authentication == true && azurerm_storage_account.state.local_user_enabled == false && azurerm_storage_account.state.sftp_enabled == false
    error_message = "sign-in must be Entra ID only"
  }

  assert {
    condition     = azurerm_storage_account.state.allow_nested_items_to_be_public == false && azurerm_storage_account.state.cross_tenant_replication_enabled == false
    error_message = "no blob may be public or copied to another tenant by a rule"
  }

  assert {
    condition     = azurerm_storage_account.state.public_network_access == "Enabled" && length(azurerm_storage_account.state.network_rules) == 0
    error_message = "the pipeline and the factory reach the state from GitHub's machines"
  }

  assert {
    condition     = azurerm_storage_account.state.https_traffic_only_enabled == true && azurerm_storage_account.state.min_tls_version == "TLS1_2"
    error_message = "no plain HTTP or old TLS"
  }

  assert {
    condition     = azurerm_storage_account.state.blob_properties[0].versioning_enabled == true
    error_message = "an overwritten state must stay as an old version"
  }

  assert {
    condition     = azurerm_storage_account.state.blob_properties[0].delete_retention_policy[0].days == 30 && azurerm_storage_account.state.blob_properties[0].delete_retention_policy[0].permanent_delete_enabled == false
    error_message = "a deleted blob must stay for 30 days, whatever is asked"
  }

  assert {
    condition     = azurerm_storage_account.state.blob_properties[0].container_delete_retention_policy[0].days == 30
    error_message = "a deleted container must stay for 30 days"
  }

  assert {
    condition     = azurerm_storage_container.state.name == "tfstate" && azurerm_storage_container.state.container_access_type == "private" && azurerm_storage_container.state.storage_account_id == azurerm_storage_account.state.id
    error_message = "the container must be tfstate, private and in this account"
  }

  assert {
    condition     = alltrue([for tags in [azurerm_resource_group.factory.tags, azurerm_storage_account.state.tags, azurerm_user_assigned_identity.deploy.tags] : tags == var.tags])
    error_message = "what takes tags must carry the boundary's"
  }
}

run "role" {
  assert {
    condition     = azurerm_role_definition.deploy.name == "factory-deploy-acme-orders-dev" && azurerm_role_definition.deploy.scope == "/subscriptions/33333333-3333-3333-3333-333333333333" && azurerm_role_definition.deploy.assignable_scopes == tolist(["/subscriptions/33333333-3333-3333-3333-333333333333"])
    error_message = "the role must be the boundary's own and usable in its subscription only"
  }

  assert {
    condition     = length(azurerm_role_definition.deploy.permissions) == 1 && azurerm_role_definition.deploy.permissions[0].actions == tolist(["*"]) && length(coalesce(azurerm_role_definition.deploy.permissions[0].data_actions, [])) == 0
    error_message = "the role must allow management only, and no data"
  }

  assert {
    condition = toset(azurerm_role_definition.deploy.permissions[0].not_actions) == toset([
      "Microsoft.Authorization/*/write",
      "Microsoft.Authorization/*/delete",
      "Microsoft.Authorization/*/action",
      "Microsoft.Authorization/elevateAccess/Action",
      "Microsoft.Insights/diagnosticSettings/write",
      "Microsoft.Insights/diagnosticSettings/delete",
      "Microsoft.Network/virtualNetworks/write",
      "Microsoft.Network/virtualNetworks/delete",
      "Microsoft.Network/virtualNetworks/subnets/write",
      "Microsoft.Network/virtualNetworks/subnets/delete",
      "Microsoft.Network/virtualNetworks/virtualNetworkPeerings/write",
      "Microsoft.Network/virtualNetworks/virtualNetworkPeerings/delete",
      "Microsoft.Network/virtualNetworks/peer/action",
      "Microsoft.Network/routeTables/write",
      "Microsoft.Network/routeTables/delete",
      "Microsoft.Network/routeTables/routes/write",
      "Microsoft.Network/routeTables/routes/delete",
      "Microsoft.Network/networkManagers/*",
      "Microsoft.Subscription/*",
      "Microsoft.Management/*",
      "Microsoft.ManagedServices/*",
      "Microsoft.Solutions/*",
      "Microsoft.Blueprint/blueprintAssignments/write",
      "Microsoft.Blueprint/blueprintAssignments/delete",
      "Microsoft.Resources/deploymentStacks/manageDenySetting/action",
      "Microsoft.Resources/subscriptions/resourceGroups/moveResources/action",
      "Microsoft.Storage/storageAccounts/joinPerimeter/action",
      "Microsoft.Compute/galleries/share/action",
      "Microsoft.Purview/consents/write",
      "Microsoft.Purview/consents/delete",
      "Microsoft.Capacity/*",
      "Microsoft.BillingBenefits/*",
      "*/unregister/action",
    ])
    error_message = "every exclusion must be there. Taking one away gives the team more"
  }

  assert {
    condition     = azurerm_role_assignment.deploy.role_definition_id == "/subscriptions/33333333-3333-3333-3333-333333333333/providers/Microsoft.Authorization/roleDefinitions/11111111-aaaa-aaaa-aaaa-111111111111"
    error_message = "the deploy identity must get this role, by its plain ID"
  }

  assert {
    condition     = alltrue([for grant in [azurerm_role_assignment.deploy, azurerm_role_assignment.grants, azurerm_role_assignment.data["Storage Blob Data Contributor"], azurerm_role_assignment.data["Storage Queue Data Contributor"]] : grant.scope == "/subscriptions/33333333-3333-3333-3333-333333333333" && grant.principal_id == "12121212-1212-1212-1212-121212121212" && grant.principal_type == "ServicePrincipal"])
    error_message = "each role must be for the deploy identity, on this subscription"
  }
}

run "condition" {
  assert {
    condition     = azurerm_role_assignment.grants.role_definition_name == "Role Based Access Control Administrator" && azurerm_role_assignment.grants.condition_version == "2.0"
    error_message = "it may grant roles only through the role made for that, with a condition"
  }

  assert {
    condition     = azurerm_role_assignment.grants.condition == "((!(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})) OR (@Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {7f951dda-4ed3-4680-a7ca-43fe172d538d, 4abbcc35-e782-43d8-92c5-2d3f1bd2253f, a7ffa36f-339b-4b5c-8bdf-e2c188b2c0eb, 5e0bd9bd-7b93-4f28-af87-19fc36ad61bd, 8ebe5a00-799e-43f5-93ac-243d3dce84a7, 1407120a-92aa-4202-b7e9-c0e197c71c8f, ba92f5b4-2d11-453d-a403-e96b0029c9fe, 2a2b9908-6ea1-4ae2-8e65-a410df84e7d1, 974c5e8b-45b9-4653-ba55-5f855dd0fb88, 8a0f0c08-91a1-4084-bc3d-661d67233fed, c6a89b2d-59bc-44d0-9896-0f6e12d7b80a, 19e7f393-937e-4f77-808e-94535e297925, 22222222-aaaa-aaaa-aaaa-222222222222, 55555555-aaaa-aaaa-aaaa-555555555555} AND @Request[Microsoft.Authorization/roleAssignments:PrincipalId] ForAnyOfAllValues:GuidNotEquals {12121212-1212-1212-1212-121212121212} AND (@Request[Microsoft.Authorization/roleAssignments:PrincipalType] ForAnyOfAnyValues:StringEqualsIgnoreCase {'ServicePrincipal'} OR @Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {2a2b9908-6ea1-4ae2-8e65-a410df84e7d1}))) AND ((!(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})) OR (@Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {7f951dda-4ed3-4680-a7ca-43fe172d538d, 4abbcc35-e782-43d8-92c5-2d3f1bd2253f, a7ffa36f-339b-4b5c-8bdf-e2c188b2c0eb, 5e0bd9bd-7b93-4f28-af87-19fc36ad61bd, 8ebe5a00-799e-43f5-93ac-243d3dce84a7, 1407120a-92aa-4202-b7e9-c0e197c71c8f, ba92f5b4-2d11-453d-a403-e96b0029c9fe, 2a2b9908-6ea1-4ae2-8e65-a410df84e7d1, 974c5e8b-45b9-4653-ba55-5f855dd0fb88, 8a0f0c08-91a1-4084-bc3d-661d67233fed, c6a89b2d-59bc-44d0-9896-0f6e12d7b80a, 19e7f393-937e-4f77-808e-94535e297925, 22222222-aaaa-aaaa-aaaa-222222222222, 55555555-aaaa-aaaa-aaaa-555555555555} AND @Resource[Microsoft.Authorization/roleAssignments:PrincipalId] ForAnyOfAllValues:GuidNotEquals {12121212-1212-1212-1212-121212121212}))"
    error_message = "the condition must allow the listed roles and no other, and bar the deploy identity itself, when granting and when removing. People may only get to read files"
  }

  assert {
    condition     = length(regexall("12121212-1212-1212-1212-121212121212", azurerm_role_assignment.grants.condition)) == 2
    error_message = "the condition must bar the deploy identity twice"
  }

  assert {
    condition     = length(azurerm_role_assignment.grants.condition) < 8192
    error_message = "Azure allows 8 KB for a condition"
  }
}

run "lock" {
  assert {
    condition     = azurerm_management_lock.factory.lock_level == "ReadOnly" && azurerm_management_lock.factory.name == "factory"
    error_message = "the factory's group must be read-only"
  }

  assert {
    condition     = azurerm_management_lock.factory.scope == "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/factory-acme-orders-dev" && azurerm_resource_group.factory.name == "factory-acme-orders-dev"
    error_message = "the lock must cover the whole group"
  }

  assert {
    condition     = azurerm_user_assigned_identity.deploy.resource_group_name == "factory-acme-orders-dev" && azurerm_user_assigned_identity.deploy.name == "factory-deploy" && azurerm_user_assigned_identity.deploy.location == "eastus"
    error_message = "the identity must be in the locked group"
  }
}

run "join" {
  assert {
    condition     = azurerm_role_definition.subnet_join.name == "factory-subnet-join-acme-orders-dev" && azurerm_role_definition.subnet_join.scope == "/subscriptions/33333333-3333-3333-3333-333333333333" && azurerm_role_definition.subnet_join.assignable_scopes == tolist(["/subscriptions/33333333-3333-3333-3333-333333333333"])
    error_message = "items look the role up by this name in the subscription"
  }

  assert {
    condition     = length(azurerm_role_definition.subnet_join.permissions) == 1 && toset(azurerm_role_definition.subnet_join.permissions[0].actions) == toset(["Microsoft.Network/virtualNetworks/read", "Microsoft.Network/virtualNetworks/subnets/read", "Microsoft.Network/virtualNetworks/subnets/join/action", "Microsoft.Network/routeTables/read"]) && length(coalesce(azurerm_role_definition.subnet_join.permissions[0].data_actions, [])) == 0
    error_message = "the role may join and read, and nothing else"
  }
}

run "join_without_network" {
  variables {
    network = null
  }

  assert {
    condition     = azurerm_role_definition.subnet_join.name == "factory-subnet-join-acme-orders-dev" && azurerm_role_definition.subnet_join.scope == "/subscriptions/33333333-3333-3333-3333-333333333333" && azurerm_role_definition.subnet_join.assignable_scopes == tolist(["/subscriptions/33333333-3333-3333-3333-333333333333"])
    error_message = "items look the role up by this name in the subscription"
  }

  assert {
    condition     = length(azurerm_role_definition.subnet_join.permissions) == 1 && toset(azurerm_role_definition.subnet_join.permissions[0].actions) == toset(["Microsoft.Network/virtualNetworks/read", "Microsoft.Network/virtualNetworks/subnets/read", "Microsoft.Network/virtualNetworks/subnets/join/action", "Microsoft.Network/routeTables/read"]) && length(coalesce(azurerm_role_definition.subnet_join.permissions[0].data_actions, [])) == 0
    error_message = "the role may join and read, and nothing else"
  }
}

run "search_index" {
  variables {
    network = null
  }

  assert {
    condition     = azurerm_role_definition.search_index.name == "factory-search-index-acme-orders-dev" && azurerm_role_definition.search_index.scope == "/subscriptions/33333333-3333-3333-3333-333333333333" && azurerm_role_definition.search_index.assignable_scopes == tolist(["/subscriptions/33333333-3333-3333-3333-333333333333"])
    error_message = "items look the role up by this name in the subscription"
  }

  assert {
    condition     = length(azurerm_role_definition.search_index.permissions) == 1 && toset(azurerm_role_definition.search_index.permissions[0].actions) == toset(["Microsoft.Search/searchServices/indexes/read", "Microsoft.Search/searchServices/indexes/write", "Microsoft.Search/searchServices/indexes/delete"]) && length(coalesce(azurerm_role_definition.search_index.permissions[0].data_actions, [])) == 0
    error_message = "the role may make and remove indexes, and nothing else"
  }
}

run "data" {
  assert {
    condition     = toset([for grant in azurerm_role_assignment.data : grant.role_definition_name]) == toset(["Storage Blob Data Contributor", "Storage Queue Data Contributor"])
    error_message = "the deploy identity must get these two data roles only"
  }

  assert {
    condition     = alltrue([for grant in azurerm_role_assignment.data : grant.condition == null])
    error_message = "the data roles have no condition"
  }
}

run "waits" {
  assert {
    condition     = time_sleep.role_removed.destroy_duration == "10m"
    error_message = "Azure needs up to ten minutes to take a role away, and the lock must stay on until then"
  }

  assert {
    condition     = time_sleep.role_removed.create_duration == "60s"
    error_message = "the lock must be in force before the role is given"
  }
}

run "subscription_in_capitals" {
  command = plan

  variables {
    boundary = {
      id       = "acme-orders-dev"
      app      = "orders"
      env      = "dev"
      region   = "eastus"
      place    = "workloads/nonprod"
      cloud_id = "99999999-0000-0000-0000-00000000000A"
    }
    network = null
  }

  assert {
    condition     = azurerm_role_assignment.deploy.scope == "/subscriptions/99999999-0000-0000-0000-00000000000a" && azurerm_monitor_diagnostic_setting.audit[0].target_resource_id == "/subscriptions/99999999-0000-0000-0000-00000000000a"
    error_message = "Azure writes IDs in lower case, and another form would show as a change every time"
  }
}

run "audit" {
  assert {
    condition     = azurerm_monitor_diagnostic_setting.audit[0].name == "factory-audit" && azurerm_monitor_diagnostic_setting.audit[0].target_resource_id == "/subscriptions/33333333-3333-3333-3333-333333333333"
    error_message = "the setting is factory-audit, on this subscription"
  }

  assert {
    condition     = azurerm_monitor_diagnostic_setting.audit[0].storage_account_id == var.log_destination
    error_message = "the logs go to log_destination"
  }

  assert {
    condition     = toset(azurerm_monitor_diagnostic_setting.audit[0].enabled_log[*].category) == toset(["Administrative", "Security", "ServiceHealth", "Alert", "Recommendation", "Policy", "Autoscale", "ResourceHealth"])
    error_message = "every category of the activity log is sent"
  }
}

run "audit_local" {
  state_key = "audit_local"

  variables {
    guardrails = {
      allowed_regions    = ["eastus"]
      public_ip          = "denied"
      public_storage     = "denied"
      identity_keys      = "denied"
      encryption_at_rest = "required"
      audit_logs         = "local"
      required_tags      = ["app"]
    }
    log_destination = null
  }

  assert {
    condition     = length(azurerm_monitor_diagnostic_setting.audit) == 0 && output.state != null && output.deploy_identity != null
    error_message = "with local nothing is set up, and the boundary is handed on"
  }
}
