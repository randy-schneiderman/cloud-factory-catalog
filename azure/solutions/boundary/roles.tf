# What the deploy identity may do. It gets every right after the lock is on, so a run that fails before
# that leaves an identity without rights.

locals {
  # A role allows an action if any of the identity's roles does: these are left out, not forbidden. So
  # no other role given to it may hold one of them. Reading stays possible, through the role that
  # grants roles.
  not_actions = [
    # Rights, policies, exemptions and locks. Roles are granted under the condition below.
    "Microsoft.Authorization/*/write",
    "Microsoft.Authorization/*/delete",
    "Microsoft.Authorization/*/action",
    "Microsoft.Authorization/elevateAccess/Action",

    # Where the audit logs go.
    "Microsoft.Insights/diagnosticSettings/write",
    "Microsoft.Insights/diagnosticSettings/delete",

    # The company's network. A network manager can open, peer and route one it does not own.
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

    # Cancelling, renaming or handing over the subscription.
    "Microsoft.Subscription/*",

    # Moving it to another management group, away from the company's policies. Azure asks for no right
    # on the root group.
    "Microsoft.Management/*",

    # Ways to give others rights that no condition checks: another company (Lighthouse), the publisher
    # of a managed application, the identity of a blueprint.
    "Microsoft.ManagedServices/*",
    "Microsoft.Solutions/*",
    "Microsoft.Blueprint/blueprintAssignments/write",
    "Microsoft.Blueprint/blueprintAssignments/delete",

    # Deny assignments, which would lock the company out.
    "Microsoft.Resources/deploymentStacks/manageDenySetting/action",

    # Moving resources, the network included, to another group or subscription.
    "Microsoft.Resources/subscriptions/resourceGroups/moveResources/action",

    # A perimeter overrides a storage account's own network settings.
    "Microsoft.Storage/storageAccounts/joinPerimeter/action",

    # The rest of what Azure's Contributor may not do either.
    "Microsoft.Compute/galleries/share/action",
    "Microsoft.Purview/consents/write",
    "Microsoft.Purview/consents/delete",

    # Reservations and savings plans, which commit the company for years.
    "Microsoft.Capacity/*",
    "Microsoft.BillingBenefits/*",

    # Switching a service off, such as the one that sends the audit logs.
    "*/unregister/action",
  ]

  # The roles it may grant, beside the two made below for workloads. None of them can change anything the identity
  # itself cannot: the two for clusters act inside an AKS cluster, which it can already open for itself
  # by switching on local accounts or `run_command`. The IDs are Microsoft's, the same in every tenant, checked in its
  # documentation at github.com/MicrosoftDocs/azure-docs.
  grantable = {
    "Storage Blob Data Contributor"        = "ba92f5b4-2d11-453d-a403-e96b0029c9fe"
    "Storage Blob Data Reader"             = "2a2b9908-6ea1-4ae2-8e65-a410df84e7d1"
    "Storage Queue Data Contributor"       = "974c5e8b-45b9-4653-ba55-5f855dd0fb88"
    "Storage Queue Data Reader"            = "19e7f393-937e-4f77-808e-94535e297925"
    "Storage Queue Data Message Processor" = "8a0f0c08-91a1-4084-bc3d-661d67233fed"
    "Storage Queue Data Message Sender"    = "c6a89b2d-59bc-44d0-9896-0f6e12d7b80a"
    "AcrPull"                              = "7f951dda-4ed3-4680-a7ca-43fe172d538d"
    "Cognitive Services OpenAI User"       = "5e0bd9bd-7b93-4f28-af87-19fc36ad61bd"
    "Search Index Data Contributor"        = "8ebe5a00-799e-43f5-93ac-243d3dce84a7"
    "Search Index Data Reader"             = "1407120a-92aa-4202-b7e9-c0e197c71c8f"

    "Azure Kubernetes Service RBAC Writer"       = "a7ffa36f-339b-4b5c-8bdf-e2c188b2c0eb"
    "Azure Kubernetes Service Cluster User Role" = "4abbcc35-e782-43d8-92c5-2d3f1bd2253f"
  }

  roles = join(", ", concat(values(local.grantable), [
    azurerm_role_definition.subnet_join.role_definition_id,
    azurerm_role_definition.search_index.role_definition_id,
  ]))
  self = azurerm_user_assigned_identity.deploy.principal_id

  # Only the listed roles, never to itself, and to apps only, not to people: but for reading files,
  # which data-landing-zone also gives to groups. A new grant is in the request, one to remove is the
  # resource, and whoever holds it may be removed.
  apps_only = join("", [
    " AND (@Request[Microsoft.Authorization/roleAssignments:PrincipalType] ForAnyOfAnyValues:StringEqualsIgnoreCase {'ServicePrincipal'}",
    " OR @Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${local.grantable["Storage Blob Data Reader"]}})",
  ])
  grant_condition = join(" AND ", [for rule in [["write", "@Request", local.apps_only], ["delete", "@Resource", ""]] : join("", [
    "((!(ActionMatches{'Microsoft.Authorization/roleAssignments/${rule[0]}'}))",
    " OR (${rule[1]}[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${local.roles}}",
    " AND ${rule[1]}[Microsoft.Authorization/roleAssignments:PrincipalId] ForAnyOfAllValues:GuidNotEquals {${local.self}}${rule[2]}))",
  ])])
}

resource "azurerm_role_definition" "deploy" {
  name              = "factory-deploy-${var.boundary.id}"
  description       = "Cloud factory: what the pipeline of ${var.boundary.id} may do in its subscription."
  scope             = local.subscription
  assignable_scopes = [local.subscription]

  permissions {
    actions     = ["*"]
    not_actions = local.not_actions
  }
}

# Made without a network too, so that adding one later needs no other change.
resource "azurerm_role_definition" "subnet_join" {
  name              = "factory-subnet-join-${var.boundary.id}"
  description       = "Cloud factory: lets a workload of ${var.boundary.id} join a subnet of the company's network."
  scope             = local.subscription
  assignable_scopes = [local.subscription]

  permissions {
    actions = [
      "Microsoft.Network/virtualNetworks/read",
      "Microsoft.Network/virtualNetworks/subnets/read",
      "Microsoft.Network/virtualNetworks/subnets/join/action",
      "Microsoft.Network/routeTables/read",
    ]
  }
}

# Azure's own roles either fill an index that is there, or manage the whole search service.
resource "azurerm_role_definition" "search_index" {
  name              = "factory-search-index-${var.boundary.id}"
  description       = "Cloud factory: lets a workload of ${var.boundary.id} make and remove the indexes of its search service."
  scope             = local.subscription
  assignable_scopes = [local.subscription]

  permissions {
    actions = [
      "Microsoft.Search/searchServices/indexes/read",
      "Microsoft.Search/searchServices/indexes/write",
      "Microsoft.Search/searchServices/indexes/delete",
    ]
  }
}

# The one role with rights over what is in the locked group, so it is gone while the lock is. The other
# three stay: none of them can change the trust, the account or its settings, or give this role back.
resource "azurerm_role_assignment" "deploy" {
  scope              = local.subscription
  role_definition_id = azurerm_role_definition.deploy.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.deploy.principal_id
  principal_type     = "ServicePrincipal"

  depends_on = [time_sleep.role_removed, azurerm_monitor_diagnostic_setting.audit]

  lifecycle {
    # The trust too: the role goes before it changes, even if the wait is not in the state.
    replace_triggered_by = [time_sleep.role_removed, terraform_data.trusted]
  }
}

resource "azurerm_role_assignment" "grants" {
  scope                = local.subscription
  role_definition_name = "Role Based Access Control Administrator"
  principal_id         = azurerm_user_assigned_identity.deploy.principal_id
  principal_type       = "ServicePrincipal"
  condition            = local.grant_condition
  condition_version    = "2.0"

  depends_on = [azurerm_management_lock.factory]
}

# The state is reached through the first. Neither role can delete an old version of a blob for good.
resource "azurerm_role_assignment" "data" {
  for_each = toset(["Storage Blob Data Contributor", "Storage Queue Data Contributor"])

  scope                = local.subscription
  role_definition_name = each.key
  principal_id         = azurerm_user_assigned_identity.deploy.principal_id
  principal_type       = "ServicePrincipal"

  depends_on = [azurerm_management_lock.factory]
}
