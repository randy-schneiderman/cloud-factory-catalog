# azure/boundary

What goes inside one app environment's subscription: the storage account for the team's Terraform
state, the deploy identity that the team's pipeline runs as, its roles, and the audit logs. The factory
runs it for every boundary, after `account`; teams are not offered it.

| Input | Meaning |
|---|---|
| `boundary` | `id` is part of the names, `cloud_id` is the subscription, `region` is where the state is kept, `env` must match `deploy_subject` |
| `deploy_subject` | the one GitHub token subject that may deploy |
| `state_bucket` | the exact name of the storage account for the state |
| `tags` | set on the group, the storage account and the identity when they are made, and not changed later |
| `network` | only checked: it must be in this subscription. The identity can join its subnets anyway |
| `guardrails` | only `audit_logs` is used here; `account` applies the guardrails |
| `log_destination` | resource ID of a storage account for [the audit logs](#audit-logs). Required when `audit_logs` is `central` |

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
| Role for workloads that make the indexes of their own search service | `factory-search-index-<boundary.id>` |
| Diagnostic setting on the subscription, when `audit_logs` is `central` | `factory-audit` |

The names `factory-<boundary.id>` and `factory-deploy` must stay: a rule in `account` relies on both.

The deploy identity gets every right after the lock is on, and its own role a minute later, once
[the audit logs](#audit-logs) are sent. If a first run fails before the lock is on, it can do nothing.
Its other three roles do not wait for the setting, but a failed first run hands nothing to the team.

## Before the first run

A new subscription has few services switched on. Without `Microsoft.Storage`,
`Microsoft.ManagedIdentity` and, with `central`, `Microsoft.Insights` the first run fails. The factory's
root for this module switches them on, and
[more for the items teams use](../../README.md#services-that-a-new-subscription-lacks). This module does not:
Terraform's resource for that fails where one is registered already.

The factory's applying identity needs `Owner` on the subscription, or a role that can write role
definitions, role assignments, locks and diagnostic settings. Which rights it needs on the storage account
in `log_destination` is not proven.

## Audit logs

With `central`, the diagnostic setting `factory-audit` sends all eight categories of the activity log
to the storage account in `log_destination`. The activity log holds changes to resources and access. It
does not hold reading of data, such as a blob or a secret: that needs a setting on each resource, and
this module makes none.

- **Nothing is sent before this module has run.** Azure keeps its own copy for 90 days. Entries from
  before the setting are not sent.
- **The deploy role waits for the setting**, and so do both outputs: they are handed on only when it was
  made with the destination of now.
- When `log_destination` changes, the setting is updated in place. The lock stays on, since the setting is
  on the subscription and not in the locked group.
- If the setting fails in a run that also gives the role back ([a new `deploy_subject`](#changing-it)),
  the role is not given, and the team cannot deploy until an apply succeeds.
- The storage account's firewall, if it has one, must let trusted Microsoft services in.

**What a removal does.** A change to `local` deletes the setting. So does taking the whole module out of the
root, which is not stopped. From then on nothing is sent; what is in the storage account stays.

The setting holds only while nobody can remove it. These can:

- whoever has `Microsoft.Insights/diagnosticSettings/write` or `delete` here: `Owner`, `Contributor`
  and `Monitoring Contributor`, also when inherited from a management group. The deploy identity's role
  leaves both out
- the factory's own identity
- whoever may change the storage account in `log_destination`: they can delete the logs

## State

- Sign-in is Entra ID only: no account keys, no public blobs. The account's endpoint is public, since the
  pipeline reaches the state from GitHub.
- Every version is kept. No rule deletes old ones, so they add up; they are small.
- A deleted or overwritten blob stays as an old version, and a deleted container can be restored for 30
  days.
- The state is in one region, in three copies (LRS).
- A plan that would destroy the group, the account or the container stops (`prevent_destroy`). Taking
  the whole module out of the root is not stopped, and takes [the audit setting](#audit-logs) with it.

**The team's pipeline can write and delete all state**, and delete the container too. The lock does not
stop that: it covers Azure's management calls, not calls to the storage itself. Through the same door the
pipeline can also:

- **switch off soft delete of blobs**, or shorten it. The next run of this module puts it back
- **switch on a static website**, which anyone can read, and copy state into it. No policy stops that

It cannot switch off versioning or soft delete of containers, or delete an old version for good (from
memory). **So old versions are what the state is restored from; do not count on soft delete of blobs.**

To restore, sign in with `Storage Blob Data Contributor` on the account. After a deleted container, do it
within 30 days, **and before the next run of this module**: a run that finds no container tries to make a
new one, which the lock refuses. If a new container has taken the name, delete that one first. Untested:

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

The subject ends in `runner_environment:github-hosted`, so a job on a runner of the team's own cannot sign
in. Such a machine could skip every check of the workflow.

## What the deploy identity may do

Four roles, all on this subscription only:

| Role | For |
|---|---|
| `factory-deploy-<boundary.id>` | managing resources: everything, less [the list below](#what-it-may-not-do) |
| `Role Based Access Control Administrator`, with a condition | granting and removing the roles listed below, never for itself, and to people only `Storage Blob Data Reader` |
| `Storage Blob Data Contributor`, `Storage Queue Data Contributor` | the state, and the storage of the apps |

It may grant only these: `factory-subnet-join-<boundary.id>`, `factory-search-index-<boundary.id>`, `Storage Blob Data Contributor` and
`Reader`, `Storage Queue Data Contributor`, `Reader`, `Message Processor` and `Message Sender`, `AcrPull`,
`Cognitive Services OpenAI User`, `Search Index Data Contributor` and `Reader`, and for the runners of
[`kubernetes-service`](../kubernetes-service/README.md) `Azure Kubernetes Service RBAC Writer` and
`Azure Kubernetes Service Cluster User Role`. An item that needs another adds it to `grantable` in
`roles.tf` in the same change.

## What it may not do

| Left out of its role | Because it could |
|---|---|
| all changes in `Microsoft.Authorization` | give itself roles, or lift policies and locks |
| `diagnosticSettings` | stop the audit logs. Teams cannot set these on their own resources either |
| virtual networks, subnets, peerings (`peer/action` too), route tables | change the company's network |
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
remove it. Sign-in and reading and writing state go on. [Below](#changing-it) is how a run of this module
changes something there.

It does not cover the storage endpoint: [see above](#state) what the pipeline can change in the state
account through that.

## Known limits

Whoever controls the team's repository, or gets code into its pipeline, can still do this:

- **Delete the company's network, if its group has no lock.** Azure lets whoever may delete a resource
  group delete everything in it, also what their role leaves out. The same goes for anything else the
  company keeps in this subscription. **So the network team puts a delete lock (`CanNotDelete`) on the
  network's group before the handoff.** A read-only lock may also stop workloads joining its subnets.
  - The delete lock has a price: Azure then refuses to delete role assignments in that group too. So an app
    that was given the join role on a subnet cannot be removed or replaced in full until the network team
    lifts the lock for it.
- **Run as any identity of the subscription.** It can attach one to a machine it makes, or add a trust to
  one outside the locked group.
  - `factory-deploy` itself too, if a type of resource slips through the rule in `account` that
    [refuses this](../account/README.md#our-own-rules). Code there has the deploy identity's rights without
    GitHub, the workflow or an approval, and keeps them after `deploy_subject` changes.
  - **So put no stronger identity in this subscription**, such as one of the company's automation.
- **Give the listed roles to any app**, of any owner, on the whole subscription. The condition does not see
  where a role is given. `Azure Kubernetes Service RBAC Writer` on the subscription amounts to administrator
  of every AKS cluster in it and of its nodes.
- **Give `Storage Blob Data Reader` to anyone**, people and guests included. On the whole subscription that
  includes the state. The condition keeps people from the other roles, but not from this one, which
  `data-landing-zone` gives to groups.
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
- **Publish the state**, through a static website on its account.
- **Break its own boundary**: delete the state, which is recoverable, or grants that others made with a
  listed role.

What `account` leaves open under each guardrail is in [its README](../account/README.md#what-stays-open).

## Changing it

**A new `deploy_subject` stops the team's deploys for some fifteen minutes.** Every new release of the deploy
workflow brings one. One apply does it all, in this order:

1. remove the role `factory-deploy-<boundary.id>` from the deploy identity
2. wait ten minutes, since Azure can take that long to act on it
3. remove the lock
4. change the trust
5. put the lock back, and wait a minute
6. give the role back

**If a step fails, the lock is still on or the role is gone.** Apply again: it goes on from there, unless
[the run stopped half way through making the lock or the role](#a-run-that-stopped-half-way). Until an
apply succeeds the team cannot deploy.

No run of this module has the lock off while the pipeline has its role, **if the job that applies it keeps
two rules**. The module cannot keep them itself: it does not see a role that is not in its state, so the
next change would lift the lock with that role on.

- A new `deploy_subject` is applied only after the last boundary apply succeeded.
- Before each apply, the job looks for a `factory-deploy-<boundary.id>` role assignment that is not in the
  state, deletes it and waits ten minutes.

**When somebody deleted the lock**, the pipeline keeps its role until the next run. That run keeps the
order above when something under the lock changes. A lock found missing without any other change is just
put back. **Then check the identity's federated credentials for one the factory did not make**: without the
lock, the pipeline could have added its own.

```sh
az identity federated-credential list --subscription <cloud_id> \
  --resource-group factory-<boundary.id> --identity-name factory-deploy --output table
```

There is one, `github`.

- [Pause the team's deploys](../../README.md#change-what-is-under-the-lock) first. One that is running fails
  halfway.
- Its other three roles stay. None of them can change the trust or the account's settings, or give the
  first role back, so taking them away too would add steps that can fail and protect nothing.
- The same happens when the state account or its container has to change: with a new version of this module
  that changes them, or after someone switched off soft delete of blobs.
- Tags on the group, the account and the identity are left alone after the first run, so that a changed
  tag or one that a company policy adds does not take the role away in every run. They cannot be changed
  while the lock is on.
- A changed `boundary.id`, `region` or `state_bucket` stops the plan: the state would be lost.
- The roles and the condition change in place.

A tenant holds at most 5,000 custom roles, and each boundary makes three, so about 1,600 boundaries.

### From 0.1.0 to 0.1.1

0.1.1 takes only a `deploy_subject` that ends in `:runner_environment:github-hosted`, and 0.1.0 refuses it.
The factory writes that ending from 0.2.0 on. **So upgrade the factory and this item together**: with only
one of them the plan stops, and nothing changes.

**The upgrade changes the trust.** The role `factory-deploy-<boundary.id>` and the lock are replaced, in the
order above, and the team's deploys pause until the apply has succeeded and the team uses the new release of
the deploy workflow.

- The two rules above hold here too: only after the last boundary apply succeeded, and look for a leftover
  role first.
- The plan changes `azurerm_federated_identity_credential.github` and replaces
  `azurerm_role_assignment.deploy`, `azurerm_management_lock.factory`, `time_sleep.role_removed` and
  `terraform_data.trusted`. Look twice if it deletes or replaces anything else.
- The team's repository must send the claim `runner_environment` in its subject too. Without it sign-in
  fails.

## A run that stopped half way

Terraform records the lock about two minutes after Azure made it, and the role only after waiting for
Azure to copy it everywhere. A run that is cancelled or runs out of time in between leaves a lock or a
role that Terraform does not know, and every retry fails with "already exists". So give the job 30 minutes
or more. **Neither fix below was tried on Azure**, and the commands are untested.

**The lock already exists:**

1. See that the `factory-deploy-<boundary.id>` role assignment is gone, and has been for ten minutes. The
   subscription's activity log shows when it was removed; if in doubt, wait ten minutes.
2. Import the lock into the module's `azurerm_management_lock.factory`, or delete it. Then apply. Its ID is
   `/subscriptions/<cloud_id>/resourceGroups/factory-<boundary.id>/providers/Microsoft.Authorization/locks/factory`.

```sh
az role assignment list --subscription <cloud_id> --assignee <deploy_as> --output table
az lock delete --subscription <cloud_id> --resource-group factory-<boundary.id> --name factory
```

**The role already exists:** delete that role assignment, and apply. **Never delete the lock first.**

```sh
az role assignment delete --subscription <cloud_id> --assignee <deploy_as> \
  --role factory-deploy-<boundary.id> --scope /subscriptions/<cloud_id>
```

## Not proven live

The tests use a simulated provider, and the real one was run against a local stand-in for Azure only.
From Microsoft's documentation, not from a real tenant:

- that the lock does not stop signing in through the federated credential, or reading, writing and leasing
  state with Entra ID
- that `factory-search-index` is enough to make an index: its three actions are from memory
- that Azure accepts the condition, and refuses a person for the roles that are for apps. If the condition
  is refused, the apply fails and nothing is handed on
- that ten minutes are enough for a removed role, and a minute for a new lock
- the two fixes for [a run that stopped half way](#a-run-that-stopped-half-way)
- that the lock on the group does not stop the role on the subscription from being removed
- that subnets can still be joined under the network team's delete lock
- that the activity log reaches a storage account that refuses shared keys
- that `Microsoft.Insights`, switched on by the root in the same run, is ready when the setting is made.
  If the run fails on it, apply again
- that the exclusions stop everything in the table, and what Azure's own roles hold. Microsoft can change
  those at any time
- GitHub's subject format. Its documentation lists the claim `runner_environment`, but does not say that a
  subject may hold it. If GitHub refuses it, sign-in fails; nothing opens

From memory only: what can be switched off through the storage endpoint, that a signed link lasts seven
days at most, and what is said about gateways, DNS zones, Defender, budgets and copies of disks.
