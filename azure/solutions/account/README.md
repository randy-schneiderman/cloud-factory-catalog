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
| `allowed_regions` | "Allowed locations" and "Allowed locations for resource groups" |
| `public_ip` = `denied` | "Not allowed resource types": public IP addresses and prefixes, Front Door (`Microsoft.Cdn/profiles`, `Microsoft.Network/frontDoors`) |
| | public access refused for Container Apps environments, Container Instances, container registries, key vaults, AI Search and Synapse, each by its own built-in policy |
| | [our own rules](#our-own-rules) for AKS, PostgreSQL flexible server, Azure OpenAI and other AI services, virtual machines and scale sets |
| `public_storage` = `denied` | "Storage account public access should be disallowed", and a rule of our own for the accounts it skips |
| `identity_keys` = `denied` | "Storage accounts should prevent shared key access" |
| `encryption_at_rest` | none: Azure encrypts everything stored, and it can't be turned off. It does not mean the company holds the keys |
| `audit_logs` = `central` | none: a diagnostic setting, [below](#audit-logs) |
| `required_tags` | "Require a tag on resource groups", once per tag |

`enforced_by` is `cloud` for a value held this way, and `pipeline` for any value that restricts
nothing (`allowed`, `optional` or `local`). `required_tags` is always `pipeline`: only resource groups
are checked, and only for the tag being there, not for its value.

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
with these:

| Resource | Refused | Why not built-in |
|---|---|---|
| AKS cluster | without a private API server | can only audit |
| PostgreSQL flexible server | unless public access is `Disabled`, or it sits in a delegated subnet | lets a server through that leaves the setting out, and that one is public |
| Azure OpenAI and other AI services | unless public access is `Disabled` | accepts a list of public addresses instead |
| virtual machine, scale set | a public address asked for in its own network profile | none; a scale set's addresses are not resources of their own |
| storage account | unless `allowBlobPublicAccess` is false | skips accounts named `cluster*` or `imageregistry*` in groups named `aro-*` |

The provider can't make a definition in a subscription other than the one it is signed in to, so it
sits in the boundary's management group. It does nothing there: only this subscription has an
assignment. Azure holds at most 500 definitions in one management group.

### What `public_ip` = `denied` rules out

- virtual machines, load balancers, application gateways, VPN and NAT gateways with a public address
- public websites and webhooks that partners call, on Container Apps, AKS or behind Front Door
- a container registry below the Premium tier: only Premium can turn public access off
- filling a key vault or pushing an image from outside the network, such as from a GitHub-hosted runner
- AKS with its default way out, which makes a public address: use `userDefinedRouting`

A public website needs an exception for `public_ip`, which lifts all of its policies at once.

**Container Apps may be blocked too.** By Microsoft's documentation, an environment in a virtual
network also has a public address for outbound traffic, internal or not, in a resource group that
Azure makes in this subscription. If the policy refuses that address, no environment can be made
without an exception. Not proven either way: try it before relying on Container Apps.

### What stays open

With `public_ip` = `denied`:

- **Storage accounts** keep their public endpoint, on purpose: the pipeline reaches state through it.
  It needs a sign-in, except for a [static website](#public-storage).
- **App Service, Functions and Static Web Apps** are public by default, and nothing here stops them.
- So are SQL Database, Cosmos DB, Service Bus, Event Hubs, API Management, Recovery Services vaults
  and other services not listed above. Most ask for a sign-in or a key.
- a public address given to a single instance of a scale set after it was made

With `allowed_regions`:

- resources that Azure calls `global`, such as DNS zones, and Azure AD B2C directories
- copies in another region that a service makes by itself, such as geo-redundant storage
- where a service processes data, as opposed to where it keeps it: a global Azure OpenAI deployment,
  for instance
- resource types without a location or tags

#### Public storage

With `public_storage` = `denied`, no container can be opened to everyone. But **a storage account's
static website stays public**, whatever this setting says. It is usually switched on through the
storage data API, which Azure Policy does not see. A signed link made with an Entra sign-in still
works too.

#### Identity keys

`identity_keys` covers the keys of storage accounts, and links signed with them. It does not stop:

- secrets and certificates of app registrations, which are in Entra ID and not in a subscription
- keys of other services: Azure OpenAI, AI Search, Cosmos DB, Service Bus, a registry's admin user
- passwords and SSH keys of a storage account's local SFTP users

#### Required tags

Azure services make resource groups for themselves, and the policy refuses those too if they lack the
tags:

- AKS and Container Apps, by Microsoft's documentation, copy the tags of the cluster or environment to
  their group. So these must carry every required tag.
- Azure Backup makes the group `AzureBackupRG_<region>_<n>` for snapshots, without tags. A backup policy
  has to name a group of its own, made beforehand with the tags.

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
| a changed `boundary.id`, or a new subscription turned into a supplied one | the subscription would be cancelled |
| another `existing_id` | the old subscription would lose every guardrail while the team still works in it |
| another `place_id` | the subscription would for some time be outside both places, without the company's policies |

To move a subscription to another place, the platform owner moves it in Azure, takes
`azurerm_management_group_subscription_association.this` and `azurerm_policy_definition.own` out of the
Terraform state, imports the new placement, and applies. The definition and its assignment
`factory-own-rules` are then made anew, and the old definition can be deleted. Azure may refuse the move while that assignment uses a
definition in the old place. Not proven live.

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
- that a request which leaves a setting out is refused like one with the wrong value
- whether Container Apps can be made with `public_ip` = `denied`, and AKS with `userDefinedRouting`
- which resource groups that Azure makes carry the required tags
- that 60 seconds after the placement is long enough. If an assignment or grant fails because the
  subscription or the definition is not found, apply again
- that Azure returns the policies as written. If it does not, every plan shows a change
- that the activity log reaches a storage account that refuses shared keys
- the rights listed above, the limit of 500 definitions and the delays
