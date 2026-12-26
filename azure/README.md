# The catalog on Azure

Terraform for `hashicorp/azurerm` 5.16 and later 5.x. **Nothing here has run against a real tenant.**
The tests use a simulated provider, and some items were also tried with the real provider against local
stand-ins for Azure. [What a live test must prove](#what-a-live-test-must-prove) lists what is left.

## Items

| Item | Tier | What it makes |
|---|---|---|
| [`names`](modules/names/README.md) | module | a resource name from the company's pattern |
| [`workload-identity`](modules/workload-identity/README.md) | module | a managed identity for one workload, and its roles |
| [`object-store`](modules/object-store/README.md) | module | a storage account with private containers |
| [`private-endpoint`](modules/private-endpoint/README.md) | module | a private address for one Azure service |
| [`postgres`](modules/postgres/README.md) | module | PostgreSQL flexible server with a private address and Entra sign-in |
| [`container-service`](modules/container-service/README.md) | module | a container app for the company network |
| [`foundation`](solutions/foundation/README.md) | solution, factory only | the management groups and the company's own policies |
| [`account`](solutions/account/README.md) | solution, factory only | one environment's subscription, its guardrails and read access |
| [`boundary`](solutions/boundary/README.md) | solution, factory only | the state storage, the deploy identity, its roles and the audit logs |
| [`api-postgres`](solutions/api-postgres/README.md) | solution | an API on Container Apps with its own database |
| [`vm-backup`](solutions/vm-backup/README.md) | solution | a private Ubuntu VM with snapshots and backups |
| [`kubernetes-service`](solutions/kubernetes-service/README.md) | solution | a private AKS cluster, a workload's identity and a storage account |
| [`data-landing-zone`](blueprints/data-landing-zone/README.md) | blueprint | Data Lake Storage for incoming and curated files, and Synapse serverless SQL |
| [`private-ai-docs`](blueprints/private-ai-docs/README.md) | blueprint | an app with Azure OpenAI and AI Search over its documents |

## What holds for every item

- **Sign-in.** Entra ID. Shared storage keys, local cluster accounts and database passwords are off. The
  one exception is `vm-backup`, which signs in with an SSH key. The pipeline signs in from GitHub as
  `factory-deploy`, and workloads use identities of their own. People get read access only.
- **Audit logs.** With `audit_logs` `central`, `boundary` sends the subscription's activity log to the
  company's storage account, with a diagnostic setting. Until `boundary` has run, nothing is sent. Azure
  keeps its own copy for 90 days.
- **Callers.** The apps of `api-postgres` and `private-ai-docs` can be called by anyone on the company
  network without signing in.
- **What people can read.** Readers see resources, metrics and the activity log, not files, rows or
  Terraform state. So nothing secret belongs in `variables`, `cloud_init` or a log. The pipeline can reach
  every stored file and the state of its subscription; see
  [its known limits](solutions/boundary/README.md#known-limits).
- **Network.** The company owns it, in the boundary's own subscription. No item makes one, or a
  `privatelink` DNS zone. A container app gets a DNS zone of its own, for its own address.
- **Names.** Never change `name` after the first run. Two uses of an item with a storage account need
  names that differ in letters or digits: the account's name drops hyphens.
- **Removal.** Ask the platform team before you take an item out. The account's policies refuse to
  delete database servers and databases, virtual machines, clusters, storage accounts and blob
  containers. A run that is refused may already have removed other things. Each README says which. After a
  mistake, put the item back with the same `name` and run again.
- **Tags.** Items set the boundary's tags. Some of what Azure itself makes carries none. The guardrail
  `required_tags` is checked by Azure on resource groups only.

## Steps by hand

Some steps are done by hand, by the platform team, signed in as the factory's applying identity or as
`Owner` of the boundary's subscription. **The commands below are untested.**

### Services that a new subscription lacks

A new subscription has few services switched on. The factory's `boundary` root switches on the ones that
`boundary` and the items here use: its provider block lists them as `resource_providers_to_register`. That
runs in a plan too, so the identity that plans needs `*/register/action`. **Not proven live.** `account`
runs before it and needs none of these services. If a run of `boundary` or of an app says that a
subscription is not registered for a namespace, apply the `boundary` root again, or register it by hand
and then repeat the run:

```sh
az provider register --subscription <cloud_id> --namespace <namespace> --wait
```

An item that uses another service needs it added to that list, in the factory repo.

### Upgrade `boundary` to 0.1.1

It changes the trust: only GitHub's own runners may sign in from now on. So in every boundary the deploy
identity's role and the lock are replaced, and **the team's deploys pause**, as with any new
`deploy_subject`. Follow the steps [below](#change-what-is-under-the-lock), and upgrade the factory to 0.2.0
in the same change. [More](solutions/boundary/README.md#from-010-to-011).

### Change what is under the lock

`boundary` puts the read-only lock `factory` on the group `factory-<boundary.id>`. **Nobody has to lift it by
hand.** When something there changes, such as `deploy_subject` with a new release of the deploy workflow, the
`boundary` run takes the deploy identity's role away, lifts the lock, makes the change and puts both back.
[How](solutions/boundary/README.md#changing-it).

Until the run is done, some fifteen minutes, the team's deploys fail.

**Only apply a new `deploy_subject` after the last `boundary` apply succeeded.** And before each apply, the
job looks for a `factory-deploy-<boundary.id>` role assignment that is not in the state, deletes it and
waits ten minutes. Without both, a role that a stopped run left behind stays on while the next change
lifts the lock. So:

1. **Pause the team's pipeline**, and let running deploys end.
2. Apply the `boundary` root. The job needs a time limit of 30 minutes or more. If it fails, apply again:
   it goes on where it stopped, and until then the team cannot deploy. If it fails with "already exists" on
   the lock or the role, follow [this](solutions/boundary/README.md#a-run-that-stopped-half-way).
3. Check that the lock is there, that the subject is the new one, and that the role is back:

   ```sh
   az lock list --subscription <cloud_id> --resource-group factory-<boundary.id> --output table
   az identity federated-credential list --subscription <cloud_id> \
     --resource-group factory-<boundary.id> --identity-name factory-deploy --query "[].subject"
   az role assignment list --subscription <cloud_id> --assignee <deploy_as> --output table
   ```

   The first must show one lock, `ReadOnly`. The last must show four roles, `factory-deploy-<boundary.id>`
   among them.
4. Let the pipeline run again, with the new workflow release.

**Not tried on a real Azure yet.** The first time, also try it in a boundary that nobody uses: during the
ten-minute wait, a deploy that creates something must fail, and the lock must still be there.

## What a live test must prove

Work from the top: later checks depend on earlier ones. Each line ends with the item it belongs to.
Its README says more, most often under "Not proven live". Where nothing is said about a failure, the
fix is not known.

Use a test tenant and invented data. In every item's apply, also see that **a second plan shows no
change**.

### 1. Early checks, in this order

Run `foundation` and `account` for one test boundary first. If an assignment or grant fails because the
subscription or a definition is not found, apply again.

- [ ] A plain resource group with a storage account that meets the guardrails deploys. The identity rule
  is evaluated for every resource, so a fault in it could refuse everything. (`account`)
- [ ] A virtual machine and a container app with `factory-deploy` attached are refused, also with its ID
  in other upper and lower case. Whether case counts is not documented. (`account`)
- [ ] An App Service app with a user-assigned identity is refused, and one with only its system-assigned
  identity deploys. (`account`)
- [ ] Azure accepts `boundary`'s grant condition, with the two cluster roles in it. The deploy identity
  can give an app a listed role. It can't give a person or a group any role but
  `Storage Blob Data Reader`, also when it says the person is a service principal. *If the condition is
  refused:* the apply fails and nothing is handed on. (`boundary`)
- [ ] The read-only lock, the ten-minute wait and a new `deploy_subject`, as
  [by hand](#change-what-is-under-the-lock): during the wait a deploy that creates something fails, and
  the lock is still there. Ten minutes are enough for a removed role and a minute for a new lock. The
  lock does not stop removing the role on the subscription. (`boundary`)
- [ ] Recovery after [a run that stopped half way](solutions/boundary/README.md#a-run-that-stopped-half-way):
  both fixes work, the one for the lock and the one for the role. Neither was tried on Azure. (`boundary`)
- [ ] With a storage account and a database server that hold no data: deleting a container and a database
  is refused, from the portal and from the pipeline; so is deleting the account, the server and their
  resource groups. That the effect works on containers and databases is not documented. (`account`)
- [ ] With both exemptions on the account and on the server, the pipeline deletes them with what is
  inside, and another account and its containers are still refused. That an exemption on a parent covers
  its containers and databases is not documented. *If one is still refused:* exempt it by its own ID.
  (`account`)
- [ ] A plain virtual machine, in a group that nothing manages, cannot be deleted. (`account`)

### 2. Before anyone uses kubernetes-service

- [ ] Under the deletion policies, scale a cluster up, scale it down and see the nodes go, and update the
  node image, which replaces them. (`account`, `kubernetes-service`)
- [ ] Delete the cluster with an exemption for the cluster alone, and see its node resource group go too.
  *If the condition does not work on deletions:* drop virtual machines from the rule, which leaves teams'
  machines unprotected. (`account`, `kubernetes-service`)

### 3. Before data-landing-zone is offered

- [ ] Synapse's managed resource group passes `required_tags`. *If the first run fails on it:* the
  platform team adds an exception to `required_tags` for the boundary, then applies `account`, `boundary`
  and the app again. (`data-landing-zone`)
- [ ] `sql_admin` can sign in with a token. *If it gets `Login failed`:* set both administrators by hand
  with the client ID; if that works, the item needs a second setting. (`data-landing-zone`)
- [ ] `sql_admin` can use serverless SQL. *If it signs in and is refused:* grant it
  `Synapse SQL Administrator`, which takes a private endpoint to the workspace's `dev` address made by
  hand. (`data-landing-zone`)
- [ ] A query reads the storage, whose public access is off, through the rule for the workspace. *If it
  fails with "cannot be opened":* suspect that rule first. (`data-landing-zone`)

### 4. The rest of the organization, subscriptions and boundaries

- [ ] The limits of 64 characters for a definition's name, of 500 definitions in a management group and of
  six levels of groups. A group of the same name already in the tenant is not taken over. A definition
  and a group can be used right after they are made. *If not:* apply again. (`foundation`, `account`)
- [ ] The listed effects need no identity, parameters pass as written, Azure's additions to `metadata`
  show no change, and how long a new assignment takes to work. Azure refuses to remove, rename or retype
  a parameter in place. (`foundation`)
- [ ] Azure returns the policies as written. (`account`)
- [ ] The factory's identity has the rights each item lists, and the activity log reaches a storage
  account that refuses shared keys. (`account`, `boundary`, `foundation`)
- [ ] Azure accepts the own rules, and each guardrail's policies refuse their case, also when a request
  leaves the setting out. Nothing else gets a public address. (`account`)
- [ ] With `public_ip` `denied`, a Container Apps environment can be made, and AKS with
  `userDefinedRouting`. *If the environment is refused:* the boundary needs an exception for `public_ip`,
  until the module has a condition on who asks. Do not exempt the group by name. (`account`,
  `container-service`)
- [ ] Which groups that Azure makes carry the required tags, and the name of Backup's. (`account`)
- [ ] In a new subscription, the first `boundary` run registers `Microsoft.Insights` and makes
  `factory-audit` in that same run. *If it fails because the service is not registered:* apply
  `boundary` again. (`boundary`)
- [ ] With the lock on, signing in through the federated credential, and reading, writing and leasing
  state with Entra ID, work. GitHub's subject has the expected format, with
  `runner_environment` in it. From a runner of one's own, sign-in is refused. (`boundary`)
- [ ] The `not_actions` stop all that [the table](solutions/boundary/README.md#what-it-may-not-do) says.
  Azure's own roles can change at any time. (`boundary`)
- [ ] A deleted or overwritten state blob, and the deleted state container, come back by the
  [commands given](solutions/boundary/README.md#state). (`boundary`)
- [ ] The three actions of `factory-search-index-<boundary id>` are enough to make an index.
  (`boundary`, `private-ai-docs`)
- [ ] A move of a subscription to another place works as described. Azure may refuse it while an
  assignment uses a definition in the old place. (`account`)

### 5. The network and the modules

With a subnet for private endpoints, one delegated to `Microsoft.App/environments`, and for clusters one
with a route to a firewall.

- [ ] Subnets can still be joined under the network team's delete lock, and the deploy identity may link
  the app's DNS zone also then. (`boundary`, `container-service`)
- [ ] A private endpoint registers in a zone of another subscription, and which rights that needs. A
  policy's registration stays through later applies. Adding or removing a zone replaces the endpoint.
  (`private-endpoint`)
- [ ] A role works some minutes after its grant at the latest. (`workload-identity`)
- [ ] The storage account and containers are made with shared keys off and no call to a data address,
  also with public access off. *If Azure's answers make the provider call one:* an apply from outside the
  company network fails on such an account. (`object-store`)
- [ ] The lifecycle rules behave as described, also on append blobs and on a data lake, soft delete covers
  what they delete, unfinished blocks go after 7 days, and the region offers the archive tier.
  (`object-store`)

### 6. Each example

#### [`api-postgres`](solutions/api-postgres/README.md)

- [ ] A profile environment takes the subnet and no other can share it. Azure copies the tags to the
  managed group in time for the policy. (`container-service`)
- [ ] From the company network `url` answers, over HTTPS only. Probes, scaling to zero and the redirect
  behave. (`container-service`)
- [ ] A private image pulls, soon enough after the grant; from another subscription by the
  [order given](solutions/api-postgres/README.md#a-private-image). A later failed pull leaves the old
  revision serving. *If the first run stops at "already exists":* delete the half-made app.
  (`api-postgres`, `container-service`)
- [ ] The `az` commands for a half-made app and for seeing whether a new version serves work as written.
  (`api-postgres`)
- [ ] Azure finds a new identity when it is made administrator. *If not:* run again. The app signs in
  with its token over TLS with `sslmode=verify-full`, and can make tables. A connection without TLS is
  refused. Note how long a token lasts, and which root certificates the server's chain ends in.
  (`postgres`)
- [ ] Azure accepts the two log settings without a restart, and a failed statement is not in the log.
  (`postgres`)
- [ ] Azure refuses a standby for `small`; the region has the sizes and zones. (`postgres`)
- [ ] Remove it by [the order given](modules/postgres/README.md#removing-it-on-purpose): the refusal, the
  exemptions and the last copy. After a mistake, putting the item back makes the data usable again. A
  deleted server's backup can be restored. (`postgres`)

#### [`vm-backup`](solutions/vm-backup/README.md)

- [ ] The sizes, the image and a 30 GB disk are taken with trusted launch in the region, and the deploy
  identity's roles are enough. (`vm-backup`)
- [ ] After the first run at 23:00 UTC the vault holds a restore point, and a routed job alert reaches
  someone. (`vm-backup`)
- [ ] The vault backs the machine up with public access off, soft delete is on, the alert settings are
  accepted, and a stopped protection is turned on again by a run. (`vm-backup`)
- [ ] Azure Backup uses the group `<group>_rp1` that is there. (`vm-backup`)
- [ ] Restore by both ways, with the roles listed and a staging account without shared keys. Note whether
  `cloud_init` runs again. (`vm-backup`)
- [ ] The immutable vault refuses to delete a protected machine with restore points, and a lower
  `backup_days`; note whether also a lower `snapshot_days`. A `CanNotDelete` lock on the group refuses
  removing the protection. (`vm-backup`)
- [ ] What a change of `size` or `subnet` restarts, and that a resize between the sizes and a restored
  copy work. Remove it by [the steps given](solutions/vm-backup/README.md#removing-it).
  (`vm-backup`)

#### [`kubernetes-service`](solutions/kubernetes-service/README.md)

After section 2.

- [ ] Azure copies the cluster's tags to `<group>_nodes`. (`kubernetes-service`)
- [ ] `factory-subnet-join` on the subnet is enough, and a minute for the grant. *If nodes do not come:*
  grant the cluster's identity `Reader` on the network and the route table. (`kubernetes-service`)
- [ ] Node auto-provisioning works with `userDefinedRouting` and a private cluster, also where the way out
  is the company's gateway, and AKS takes `100.65.0.0/16` for services. (`kubernetes-service`)
- [ ] From a runner, a `deployers` identity deploys with `kubectl` and Helm, also before the namespace
  exists. A person or group in `deployers` is refused. See what it can't make, and whether it can change its namespace's
  network policies. (`kubernetes-service`)
- [ ] A pod reads and writes the storage with the workload's identity, and see how soon a removed one
  loses it. See whether every pod can get the node's token, and try a network policy against it.
  (`kubernetes-service`)
- [ ] The weekend's upgrade hours, the quota of a new subscription, and the regions with
  `Standard_D4s_v5` in every zone. Remove it by the
  [steps given](solutions/kubernetes-service/README.md#removing-it). (`kubernetes-service`)

#### [`data-landing-zone`](blueprints/data-landing-zone/README.md)

After section 3.

- [ ] Azure accepts a workspace with no SQL administrator name or password; see who administers it without
  `sql_admin`. The deploy identity's rights are enough. (`data-landing-zone`)
- [ ] Azure refuses a person or a group in `ingest_identities`, `transform_identities` and `sql_admin`.
  (`data-landing-zone`)
- [ ] The SQL statements in the README work, `CREATE LOGIN` also when `sql_admin` is a service principal,
  and a role on a container is enough for `azcopy` and the storage SDKs. (`data-landing-zone`)
- [ ] Removing `sql_admin`: Azure may refuse to remove the last administrator. *If so:* set the old value
  again. (`data-landing-zone`)
- [ ] Getting data back takes what the README says. Try whether a role that only adds files can upload to
  a data lake. (`data-landing-zone`)

#### [`private-ai-docs`](blueprints/private-ai-docs/README.md)

- [ ] The region offers the models as `Standard` with quota. A search service's tier can change.
  (`private-ai-docs`)
- [ ] Azure takes the settings with key sign-in and public access off, and the three private endpoints.
  Terraform needs no access to the documents' data address. (`private-ai-docs`)
- [ ] The app's roles are enough to make the index, embed, search and answer, and see how soon a new role
  works. (`private-ai-docs`)
- [ ] What Azure stores of prompts and answers, and for how long. Ask Microsoft. (`private-ai-docs`)
