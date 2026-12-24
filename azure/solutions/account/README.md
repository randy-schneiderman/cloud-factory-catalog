# azure/account

One app environment's subscription: empty, in its management group, with the seven guardrails, read
access for people and audit logs. The factory runs it for every boundary; teams are not offered it.

| Input | Meaning |
|---|---|
| `boundary` | `id` becomes the subscription's name and alias, `place_id` is its management group. `existing_id` is a [supplied subscription](#a-supplied-subscription), else null. `email` is not used |
| `access` | which Entra groups may read the subscription, and as what |
| `org` | only `billing_id` is used: the billing scope that pays. It must end in `/enrollmentAccounts/<id>` or `/billingProfiles/<id>/invoiceSections/<id>`, unless the subscription is supplied |
| `guardrails` | plain values, exceptions already applied |
| `log_destination` | resource ID of a storage account. Required when `audit_logs` is `central` |
| `tags` | set on a new subscription. A supplied one keeps its own |
| `network` | not used: the network is already inside the subscription |

Outputs: `cloud_id` (the subscription ID), `admin_role` (always null) and `enforced_by`. If the
placement, a guardrail's policy or the audit logs fail, `cloud_id` and `enforced_by` stay as the last
complete run left them. For a new boundary they are empty, so it is not handed on. After a failed run
the old claims may no longer hold, since some policies may already have changed: apply again before
using them.

It uses the module [`names`](../../modules/names/README.md).

## Guardrails

Each is Azure Policy, assigned to this one subscription, and always with the effect Deny.

| Guardrail | Policies |
|---|---|
| `allowed_regions` | "Allowed locations", "Allowed locations for resource groups" and "Azure Cosmos DB allowed locations" |
| `public_ip` = `denied` | "Not allowed resource types": public IP addresses and prefixes, Front Door (`Microsoft.Cdn/profiles`, `Microsoft.Network/frontDoors`), Virtual WAN with its hubs, VPN gateways and appliances, Azure Firewall, API Management, Static Web Apps |
| | public access refused for Container Apps environments, Container Instances, container registries, AI Search, Synapse, App Service and Functions with their slots, each by its own built-in policy |
| | [our own rules](#our-own-rules) for AKS, PostgreSQL flexible server, Azure OpenAI and other AI services, key vaults, virtual machines, scale sets and their instances |
| `public_storage` = `denied` | "Storage account public access should be disallowed", and rules of our own for the accounts it skips and for [static websites](#public-storage) |
| `identity_keys` = `denied` | "Storage accounts should prevent shared key access", and a rule of our own for SFTP and local users |
| `encryption_at_rest` | none: Azure encrypts everything stored, and it can't be turned off. It does not mean the company holds the keys |
| `audit_logs` = `central` | none: a diagnostic setting, [below](#audit-logs) |
| `required_tags` | "Require a tag on resource groups", once per tag |

`enforced_by` is `cloud` for a value held this way, and `pipeline` for any value that restricts
nothing (`allowed`, `optional` or `local`). Two are always `pipeline`, though Azure refuses part of
what they rule out:

- `required_tags`: only resource groups are checked, and only for the tag being there, not its value
- `public_storage`: a [static website](#public-storage) can be switched on where Azure Policy does not
  see it

- **Existing resources.** The policies refuse new resources and changes. What is already there
  keeps running and only shows as non-compliant. So when an exception ends, look for what was made
  under it.
- **Delay.** A new or changed policy can take up to half an hour to work.
- **Changing the regions** updates the policies in place, so they never lapse.
- **Policies on the groups above** apply too, and the strictest wins. So an exception here does not
  lift what a company policy denies.
- **Built-in policies** are found by the fixed ID of their definition, since display names change.
  Microsoft can still change what one of them checks.

### Our own rules

Where no built-in policy can hold a rule, the module makes one definition, `factory-<boundary.id>`,
with these. The last three are always there, and no exception lifts them:

| Resource | Refused | Why not built-in |
|---|---|---|
| AKS cluster | without a private API server | can only audit |
| PostgreSQL flexible server | unless public access is `Disabled`, or it sits in a delegated subnet | lets a server through that leaves the setting out, and that one is public |
| Azure OpenAI and other AI services | unless public access is `Disabled` | accepts a list of public addresses instead |
| virtual machine, scale set, instance of a scale set | a public address asked for in its own network profile | none; a scale set's addresses are not resources of their own |
| key vault | unless public access is `Disabled` | lets every request through that says it recovers a deleted vault |
| storage account | with a static website, when it is switched on through Azure Resource Manager | none |
| storage account | with SFTP, or unless local users are turned off | none |
| storage account | unless `allowBlobPublicAccess` is false | skips accounts named `cluster*` or `imageregistry*` in groups named `aro-*` |
| any | with the deploy identity attached, see below | none |
| App Service or Functions app, and its slots | with any user-assigned identity attached | none |
| Service Fabric managed cluster | always | none |

**The deploy identity.** `boundary` makes the identity `factory-deploy` in the group
`factory-<boundary.id>`, and the team's pipeline runs as it. Code on a machine or app that has it attached
would have the same rights without the pipeline's checks, so attaching it is refused. Making and changing
the identity itself is not. The names must stay the same in both modules.

- **That rule does not cover App Service.** Azure lists no field for the identities attached to an app. So
  a second rule refuses every user-assigned identity on apps and slots. The cost: an app can only use its
  system-assigned identity, which is new with each app and slot, so its roles must be given again each time.
- Service Fabric managed clusters name their identities in a field of another name, so they are refused
  altogether.
- **Other services may do the same, and are not covered**: any that names an identity in a field other than
  `identity.userAssignedIdentities`.
- A federated credential added to the identity is not covered either. The lock that `boundary` puts on the
  group is what stops it.

The provider can't make a definition in a subscription other than the one it is signed in to, so it
sits in the boundary's management group. It does nothing there: only this subscription has an
assignment. Azure holds at most 500 definitions in one management group, and the
module makes three.

### Deleting what holds data

Azure has no deletion protection of its own for these, so two policies refuse to delete them, whoever asks.
They are always on, and a guardrail's exception does not lift them:

| Policy | Refuses to delete |
|---|---|
| `factory-keep-data` | PostgreSQL flexible servers, virtual machines, AKS clusters and storage accounts, and a resource group that holds one. Not the machines that are an AKS cluster's nodes |
| `factory-keep-inside` | databases of a PostgreSQL flexible server, and blob containers |

The second is there because a database and a container are resources of their own. When an item is taken out,
Terraform deletes them first, and is only then refused the server or the account.

**What an attempt looks like.** A team takes an item out of its spec. The plan shows the deletion as usual,
and the apply stops with a 403 that names the policy assignment. Terraform has by then already deleted other
parts of the item, such as private endpoints and roles. A virtual machine stays running: the provider asks
Azure to delete it without switching it off first (seen with a stand-in, not proven live). Put the item back
in the spec and apply to repair that. A change that makes Terraform replace one of these resources is refused
in the same way.

**What is still lost:**

- tables, blobs and files, and what is on the disk of a machine that somebody signs in to
- a database dropped over a database connection, and a container deleted through the storage data API: Azure
  Policy does not see either. The server's backups and the account's soft delete are the way back, for as
  long as the item keeps them
- file shares, queues and tables of a storage account
- everything of another type: separate disks, key vaults, search indexes, Synapse workspaces, backups
- a virtual machine in a resource group whose `managedBy` names an AKS cluster. AKS sets that on the group of
  its nodes, but whoever makes a group can set it too
- everything, when the subscription is cancelled

**To delete one on purpose**, the platform team lifts the policies for that one resource:

1. Give it an exemption that ends by itself, from `factory-keep-data`:

   ```sh
   az policy exemption create --name delete-orders-db --exemption-category Waiver \
     --policy-assignment /subscriptions/<id>/providers/Microsoft.Authorization/policyAssignments/factory-keep-data \
     --scope <resource ID of the server> --expires-on 2030-01-31T18:00:00Z
   ```

   Or in Terraform `azurerm_resource_policy_exemption`, with `resource_id`, `policy_assignment_id`,
   `exemption_category = "Waiver"` and `expires_on`. It can take up to half an hour to work.
2. For a server or a storage account, give it a second one, with another name and from
   `factory-keep-inside`. It should cover every database or container inside. If one is still refused, exempt
   that database or container by its own resource ID.
3. Run the team's pipeline, with the item out of the spec.
4. Delete the exemptions, if they did not go with the resource: `az policy exemption delete`, with the same
   name and scope.

To delete only one database or container, exempt just that one, from `factory-keep-inside`.

- **An item with several protected resources** needs the exemptions of each. A cluster and its storage account
  take three: one for the cluster, two for the account.
- **A policy of the company's own** that refuses deletions, from a management group above, needs its own
  exemption.
- **After a failed creation** a server or a machine may be left half made. Terraform then wants to replace it,
  and that is refused: exempt it before the next try.
- **After a trial restore** the restored server or machine can't be deleted without an exemption either.

**Who may do this.** It needs `Microsoft.Authorization/policyExemptions/write` on the resource and
`Microsoft.Authorization/policyAssignments/exempt/action` on the assignment. By default nobody has them: this
module gives people read access only, and the team's deploy identity has neither. So an owner of the
subscription or of a group above gives the platform team a role with both, on this subscription and for the
time needed, for example `Resource Policy Contributor` through Privileged Identity Management. Check first
that the role has both rights. It can also lift every guardrail, so it must go again afterwards.

Never exempt the subscription or a resource group: that lifts it for everything in there.

**Side effects:**

- `boundary`'s storage account for state and the container in it are covered too, besides their own
  lock. Ending a boundary needs both exemptions for that account, and the lock removed.
- A service that makes containers for itself can't delete them.
- An AKS cluster can still remove and replace its nodes, also the plain virtual machines of node
  auto-provisioning and of a pool of the type `VirtualMachines`: the policy leaves out machines in a group
  that a cluster manages.
- A scale set of your own with flexible orchestration also uses plain virtual machines. Removing those is
  refused, so it may not shrink.
- An AKS cluster that made a storage account for its volumes: exempt that account too before the cluster is
  deleted, or its node resource group stays.
- Databricks and other services that make and delete machines in a group of their own may not work.

### What `public_ip` = `denied` rules out

- virtual machines, load balancers, application gateways, VPN and NAT gateways with a public address
- Virtual WAN, Azure Firewall, API Management and Static Web Apps altogether, private or not: Azure gives
  them addresses that are no resource in the subscription
- Azure Route Server, which has the same type as a Virtual WAN hub (`virtualHubs`)
- App Service and Functions apps, unless `publicNetworkAccess` is `Disabled`. Reach them through a private
  endpoint
- public websites and webhooks that partners call, on Container Apps, AKS, App Service or behind Front Door
- a container registry below the Premium tier: only Premium can turn public access off
- filling a key vault or pushing an image from outside the network, such as from a GitHub-hosted runner
- AKS with its default way out, which makes a public address: use `userDefinedRouting`

A public website needs an exception for `public_ip`, which lifts all of its policies at once.

**Container Apps may be blocked too.** By Microsoft's documentation, an environment in a virtual
network also has a public address for outbound traffic, internal or not, in a resource group that
Azure makes in this subscription. If the policy refuses that address, no environment can be made
without an exception for `public_ip`. Not proven either way: try it before relying on Container Apps.

If it is refused, do not exempt the group by its name, since a team can choose names. The way out is a
condition in the policy on who asks (the application ID of the Container Apps service) together with
the group's `managedBy`. The module has no such condition yet.

### What stays open

With `public_ip` = `denied`:

- **Storage accounts** keep their public endpoint, on purpose: the pipeline reaches state through it.
  It needs a sign-in, except for a [static website](#public-storage).
- **Batch pools**: their nodes get public addresses by default.
- **Bastion Developer**: it is shared by many customers and needs no public address here. It lets people
  who sign in to Azure reach a machine from the internet.
- **App Service, in part**: Logic Apps (Standard), Functions on Container Apps and everything in an App
  Service Environment are skipped by at least one of the built-in policies, and an environment itself may
  be public. Public access may also be set through an app's `config`, which the policies do not look at.
- **SQL Database, Cosmos DB, Service Bus, Event Hubs, Recovery Services vaults** and other services not
  listed above are public by default. Most ask for a sign-in or a key.

With `allowed_regions`:

- services that keep a list of regions inside the resource, where "Allowed locations" does not look:
  versions in a Compute Gallery (`targetRegions`) and geo-replication of Event Hubs and Service Bus
  (`geoDataReplication`). API Management (`additionalLocations`) too, when `public_ip` is `allowed`. Only
  Cosmos DB has a policy for it
- resources that Azure calls `global`, such as DNS zones, and Azure AD B2C directories
- copies in another region that a service makes by itself, such as geo-redundant storage
- where a service processes data, as opposed to where it keeps it: a global Azure OpenAI deployment,
  for instance
- resource types without a location or tags

#### Public storage

With `public_storage` = `denied`, Azure refuses every container and blob that anyone could read without a
sign-in, and a static website that is switched on through Azure Resource Manager.

**A team can still switch a static website on through the storage data API**, as Terraform's provider
does. Azure Policy does not see that call, and the website is open to everyone. That is why
`enforced_by.public_storage` is `pipeline` and never `cloud`: only the check of a team's Terraform
stops it.

A signed link made with an Entra sign-in still works too.

#### Identity keys

`identity_keys` covers the keys of storage accounts, links signed with them, and local users, who sign in
to SFTP with a password or an SSH key. An account that leaves local users out of its settings is refused
as well, since the provider reads it as one that has them. It does not stop:

- secrets and certificates of app registrations, which are in Entra ID and not in a subscription
- keys of other services: Azure OpenAI, AI Search, Cosmos DB, Service Bus, a registry's admin user

#### Required tags

Azure services make resource groups for themselves, and the policy refuses those too if they lack the
tags:

- AKS and Container Apps, by Microsoft's documentation, copy the tags of the cluster or environment to
  their group. So these must carry every required tag.
- Azure Backup makes the group `AzureBackupRG_<region>_<n>` for snapshots, without tags. A backup policy
  has to name a group of its own. Azure adds a number to that name, so for the prefix `<prefix>` the group
  is `<prefix>1`: make it beforehand, with the tags.
- Synapse makes a managed group for each workspace. Whether it copies the tags is not proven.

## Access

| Role | On the subscription |
|---|---|
| `reader` | `Reader` |
| `auditor` | `Security Reader` |
| `billing_reader` | `Cost Management Reader`. Under an Enterprise Agreement, costs show only if the company lets subscription readers see charges |

Each grant is to a group. Other grants are left alone, and so are those inherited from above.

## Audit logs

With `central`, the diagnostic setting `factory-audit` sends all eight categories of the activity log
to the storage account in `log_destination`. The activity log holds changes to resources and access. It
does not hold reading of data, such as a blob or a secret: that needs a setting on each resource, and
this module makes none.

- Azure keeps its own copy for 90 days. Entries from before the setting are not sent.
- When `log_destination` changes, the setting is updated in place.
- The storage account's firewall, if it has one, must let trusted Microsoft services in.

The setting holds only while nobody can remove it. These can:

- whoever has `Microsoft.Insights/diagnosticSettings/write` or `delete` here: `Owner`, `Contributor`
  and `Monitoring Contributor`, also when inherited from a management group. `boundary` leaves both
  out of the deploy identity's role
- the factory's own identity
- whoever may change the storage account in `log_destination`: they can delete the logs

The same people, with the right to write policy assignments or exemptions (`Owner`, `Resource Policy
Contributor`), can lift the guardrails.

## A supplied subscription

With `boundary.existing_id` the module creates nothing: it places that subscription, and gives it the
same guardrails, access and audit logs. It is never cancelled by Terraform.

- **It must be empty.** Resources already there are not stopped.
- **Take away the role of the person who made it.** They are `Owner`, and an `Owner` can remove every
  guardrail. The module does not see or change that.
- It must not already be directly in the boundary's management group. If it is, the apply stops with
  "already exists". That can happen if the group is the tenant's default for new subscriptions.
- Its name and tags stay as they are.

## Deleting and moving

These plans stop (`prevent_destroy`), before anything changes:

| Change | Without the stop |
|---|---|
| a changed `boundary.id` of a subscription the module made, or a new subscription turned into a supplied one | the subscription would be cancelled |
| another `existing_id` | the old subscription would lose every guardrail while the team still works in it |
| another `place_id` | the subscription would for some time be outside both places, without the company's policies |

To move a subscription to another place, the platform owner moves it in Azure, takes
`azurerm_management_group_subscription_association.this` and the three `azurerm_policy_definition` resources
out of the Terraform state, imports the new placement, and applies. The definitions and their assignments
`factory-own-rules`, `factory-keep-data` and `factory-keep-inside` are then made anew, and the old
definitions can be deleted. Azure may refuse the move while an assignment uses a definition in the
old place. Not proven live.

**A changed `boundary.id` on a supplied subscription is not stopped.** Our own rules,
`factory-keep-data` and `factory-keep-inside` are then made anew under the new name, and for a moment the
subscription is without them. The built-in policies stay.

**Taking the whole module out of the root is not stopped**, because the setting goes with it. Then:

- every guardrail, all read access and the audit setting are removed
- a subscription the module made is **cancelled**. Azure then stops everything in it and deletes it for
  good after about 90 days. Until then it can be turned on again
- a supplied subscription is only moved out of its place, but is left without any guardrail

The provider can be told never to cancel, in the root:
`features { subscription { prevent_cancellation_on_destroy = true } }`.

If it happened, turn the subscription on again, supply it with `existing_id`, and apply.

A changed `org.billing_id` has no effect on a subscription that exists.

## Before the first run

The factory's identity needs:

- the right to create subscriptions in the billing scope
- on the management groups, the rights to move subscriptions, define and assign policies, assign roles
  and write diagnostic settings, and the same on a supplied subscription

The new subscription's alias is `boundary.id`. If one of that name is already there, the apply stops
and does not buy a second subscription.

## Not proven live

The tests use a simulated provider, and the real provider was run against a local stand-in for Azure
only. The IDs, parameters and rules of the built-in policies were read in Microsoft's repository of
them. From documentation, not from a real tenant:

- that Azure accepts our own rules, and that they refuse what they should. Their fields are on a public
  list of Azure's aliases
- that nothing else gets a public address: the list above is from documentation
- that a request which leaves a setting out is refused like one with the wrong value
- whether Container Apps can be made with `public_ip` = `denied`, and AKS with `userDefinedRouting`
- which resource groups that Azure makes carry the required tags, and the name of Backup's
- that 60 seconds after the placement is long enough. If an assignment or grant fails because the
  subscription or the definition is not found, apply again
- that Azure returns the policies as written. If it does not, every plan shows a change
- that the activity log reaches a storage account that refuses shared keys
- the rights listed above, the limit of 500 definitions and the delays

Try the rules for the deploy identity first, in this order:

1. A plain resource group and a storage account that meets the guardrails still deploy. The first rule runs
   on every type of resource, so a fault in it could refuse everything.
2. A virtual machine and a container app with `factory-deploy` attached are refused, also with its ID in
   other upper and lower case. Microsoft's own policy that attaches identities to virtual machines tests
   the same field in the same way, but the documentation does not say whether case counts.
3. An App Service app with a user-assigned identity is refused, and one with only its system-assigned
   identity deploys.

Then the policies that keep data, on a storage account and a database server without data:

1. Deleting a container and a database is refused, from the portal and from the pipeline. That the effect
   works on these two types is not in the documentation.
2. Deleting the account, the server and their resource groups is refused.
3. With both exemptions on the account and on the server, the pipeline deletes them with what is inside. That
   an exemption on the parent covers its databases and containers is not in the documentation either.
   Another account and its containers are still refused.
4. A plain virtual machine is refused, in a group that nothing manages. The condition for clusters must not
   let it through.
5. **Before any use of `kubernetes-service`:** scale a cluster up, scale it down, and see the nodes go. Then
   delete the cluster with an exemption for the cluster alone, and see its node resource group go too. If the
   condition does not work on deletions, the way back is to drop virtual machines from the rule: machines of
   teams are then not protected, but clusters work.
