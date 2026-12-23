# azure/boundary

What goes inside one app environment's subscription: the storage account for the team's Terraform
state, the deploy identity that the team's pipeline runs as, and its roles. The factory runs it for
every boundary, after `account`; teams are not offered it.

| Input | Meaning |
|---|---|
| `boundary` | `id` is part of the names, `cloud_id` is the subscription, `region` is where the state is kept, `env` must match `deploy_subject` |
| `deploy_subject` | the one GitHub token subject that may deploy |
| `state_bucket` | the exact name of the storage account for the state |
| `tags` | set on the group, the storage account and the identity when they are made, and not changed later |
| `network` | only checked: it must be in this subscription. The identity can join its subnets anyway |
| `guardrails`, `log_destination` | not used here: `account` applies them |

Outputs: `state` (`storage_account`; `bucket`, the container `tfstate`; `prefix`, `apps/`;
`resource_group`) and `deploy_identity` (`deploy_as`, the client ID; `auth`, `oidc`; `tenant_id`).

If anything they rest on fails, both outputs stay as the last complete run left them. In a new boundary
they are missing, so it is not handed on. In an older one they look the same after a failed run as after
a good one. **So the pipeline must not publish a handoff after a failed apply.** Apply again first.

## What it creates

| What | Name |
|---|---|
| Resource group | `factory-<boundary.id>` |
| Read-only lock on that group | `factory` |
| State account, with the container `tfstate` | `state_bucket` |
| Deploy identity, with its trust in GitHub | `factory-deploy` |
| Role of the deploy identity | `factory-deploy-<boundary.id>` |
| Role for workloads that must join a subnet, such as a cluster | `factory-subnet-join-<boundary.id>` |

The deploy identity gets every right after the lock is on. If a run fails before that, it can do nothing.

## Before the first run

**Register the resource providers.** A new subscription has few services switched on, and the azurerm
provider registers none by itself since version 5. Without `Microsoft.Storage` and
`Microsoft.ManagedIdentity` the first run fails. This module does not register them: Terraform's
resource for that fails where one is registered already. See [the command](../../README.md#before-boundary-register-the-resource-providers).

The factory's applying identity needs `Owner` on the subscription, or a role that can write role
definitions, role assignments and locks.

## State

- Sign-in is Entra ID only: no account keys, no public blobs. The account's endpoint is public, since the
  pipeline reaches the state from GitHub.
- Every version is kept. No rule deletes old ones, so they add up; they are small.
- A deleted blob or container can be restored for 30 days.
- The state is in one region, in three copies (LRS).
- A plan that would destroy the group, the account or the container stops (`prevent_destroy`). Taking
  the whole module out of the root is not stopped.

**The team's pipeline can write and delete all state**, and delete the container too. The lock does not
stop that: it covers Azure's management calls, not calls to the storage itself. The pipeline cannot
delete an old version for good, or change how long deleted ones are kept.

To restore, sign in with `Storage Blob Data Contributor` on the account. After a deleted container, do it
within 30 days. If a new container has taken the name, delete that one first. Untested:

```sh
az storage container list --account-name <state_bucket> --auth-mode login --include-deleted
az storage container restore --account-name <state_bucket> --auth-mode login --name tfstate \
  --deleted-version <version>
```

State can hold secrets. The data role covers the whole subscription, so **whatever has it there can read
the state**. An item gives its workloads data roles on its own storage only.

## Who can sign in

The identity has one federated credential. It accepts a token only from GitHub, made for
`api://AzureADTokenExchange`, whose subject equals `deploy_subject`. There is no key.

## What the deploy identity may do

Four roles, all on this subscription only:

| Role | For |
|---|---|
| `factory-deploy-<boundary.id>` | managing resources: everything, less [the list below](#what-it-may-not-do) |
| `Role Based Access Control Administrator`, with a condition | granting and removing the roles listed below, never for itself |
| `Storage Blob Data Contributor`, `Storage Queue Data Contributor` | the state, and the storage of the apps |

It may grant only these: `factory-subnet-join-<boundary.id>`, `Storage Blob Data Contributor` and
`Reader`, `Storage Queue Data Contributor`, `Reader`, `Message Processor` and `Message Sender`, `AcrPull`,
`Cognitive Services OpenAI User`, `Search Index Data Contributor` and `Reader`. An item whose workload
needs another adds it to `grantable` in `roles.tf` in the same change.

## What it may not do

| Left out of its role | Because it could |
|---|---|
| all changes in `Microsoft.Authorization` | give itself roles, or lift policies and locks |
| `diagnosticSettings` | stop the audit logs. Teams cannot set these on their own resources either |
| virtual networks, subnets, peerings, route tables | change the company's network |
| `networkManagers` | do the same from outside the network |
| `Microsoft.Subscription` | cancel, rename or hand over the subscription |
| `Microsoft.Management` | move the subscription away from the company's policies |
| `Microsoft.ManagedServices` (Lighthouse), `Microsoft.Solutions` (managed applications), blueprint assignments | give others rights that the condition does not see |
| deny settings of deployment stacks | lock the company out |
| moving resources | take the network to another group or subscription |
| joining a storage account to a network security perimeter | get round the settings of the state account |
| sharing image galleries, Purview consents | Azure's `Contributor` may not do these either |
| `Microsoft.Capacity`, `Microsoft.BillingBenefits` | buy reservations and savings plans for years |
| unregistering a resource provider | switch off a service the guardrails use |

**These are left out, not forbidden.** Azure adds up all roles of an identity. Never give this one another
role, here or on a management group.

The read-only lock protects the rest: the state account's settings, the identity and its trust. Nobody can
change them, delete the group or list the account's keys while it is there. The deploy identity cannot
remove it. Sign-in and reading and writing state go on. To change anything there, [lift the
lock](../../README.md#lift-the-lock-on-the-factorys-group).

## Known limits

Whoever controls the team's repository, or gets code into its pipeline, can still do this:

- **Delete the company's network, if its group has no lock.** Azure lets whoever may delete a resource
  group delete everything in it, also what their role leaves out. The same goes for anything else the
  company keeps in this subscription. **So the network team puts a delete lock (`CanNotDelete`) on the
  network's group before the handoff.** A read-only lock may also stop workloads joining its subnets.
- **Run as any identity of the subscription.** It can attach one to a machine it makes, or add a trust to
  one outside the locked group.
  - Probably `factory-deploy` itself too: the lock is not known to stop attaching it. Code on that machine
    has the deploy identity's rights without GitHub, the workflow or an approval, and keeps them after
    `deploy_subject` changes. The rights are the same, and so are the limits.
  - **So put no stronger identity in this subscription**, such as one of the company's automation.
- **Give the listed roles to anyone**, people and guests included, on the whole subscription. The
  condition checks the role, not who gets it or where. `Storage Blob Data Reader` there includes the state.
- **Hand out links to the state** and other blobs, signed with its Entra sign-in. Each works for up to
  seven days, for anyone.
- **Copy data out**: links to disks and snapshots, storage reached from the internet.
- **Leave access behind.** What it granted stays after `deploy_subject` changes, or the team loses the
  repository. If that happens, look through the role assignments, identities, federated credentials and
  machines of the subscription.
- **Change name lookup in the network.** Linking a private DNS zone to it stays possible, because items
  need that. A zone can answer for a name the company uses.
- **Change routes through a gateway**, if the network has a `GatewaySubnet` or `RouteServerSubnet`.
- **Change security groups** the network team made, unless their group has a read-only lock.
- **Switch off Defender for Cloud**, unless a company policy keeps it on.
- **Spend money**: large machines, marketplace offers. It can also delete a budget on the subscription, so
  set that on a management group. Reservations and savings plans are left out.
- **Open support requests** in the company's name. The role that grants roles includes it.
- **Break its own boundary**: delete the state, which is recoverable, or grants that others made with a
  listed role.

What `account` leaves open under each guardrail is in [its README](../account/README.md#what-stays-open).

## Changing it

- **A change in the locked group fails while the lock is on.** That is any change of `deploy_subject`,
  such as a new release of the deploy workflow. The old subject then stays in force.
- Tags on the group, the account and the identity are left alone after the first run, so that a changed
  tag or one that a company policy adds does not make every run fail. To change them, lift the lock and use
  `az tag update`.
- A changed `boundary.id`, `region` or `state_bucket` stops the plan: the state would be lost.
- The roles and the condition change in place.

A tenant holds at most 5,000 custom roles, so 2,500 boundaries.

## Not proven live

The tests use a simulated provider, and the real one was run against a local stand-in for Azure only.
From Microsoft's documentation, not from a real tenant:

- that the lock does not stop signing in through the federated credential, or reading, writing and leasing
  state with Entra ID
- that Azure accepts the condition, above all `NOT` before a comparison: Microsoft's examples show it only
  before other expressions. If it is refused, the apply fails and nothing is handed on
- that subnets can still be joined under the network team's delete lock
- that the exclusions stop everything in the table, and what Azure's own roles hold. Microsoft can change
  those at any time
- GitHub's subject format

From memory only: that a signed link lasts seven days at most, and what is said about gateways, DNS zones,
Defender, budgets and copies of disks.
