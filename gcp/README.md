# The catalog on GCP

Terraform for `hashicorp/google` 8.12. **Nothing here has run against a real organization.** The
tests use a simulated provider, and some items were also tried with the real provider against local
stand-ins for Google's APIs. [What a live test must prove](#what-a-live-test-must-prove) lists what
is left.

## Items

| Item | Tier | What it makes |
|---|---|---|
| [`names`](modules/names/README.md) | module | a resource name from the company's pattern |
| [`workload-identity`](modules/workload-identity/README.md) | module | a service account for one workload |
| [`object-store`](modules/object-store/README.md) | module | a private, versioned bucket |
| [`postgres`](modules/postgres/README.md) | module | Cloud SQL for PostgreSQL with a private address and IAM sign-in |
| [`container-service`](modules/container-service/README.md) | module | a Cloud Run service for the company network |
| [`foundation`](solutions/foundation/README.md) | solution, factory only | the folders and the company's organization policies |
| [`account`](solutions/account/README.md) | solution, factory only | one environment's project, its guardrails, read access and audit logs |
| [`boundary`](solutions/boundary/README.md) | solution, factory only | the state bucket and the deploy identity |
| [`api-postgres`](solutions/api-postgres/README.md) | solution | an API on Cloud Run with its own database |
| [`vm-backup`](solutions/vm-backup/README.md) | solution | a private VM with snapshots and backups |
| [`kubernetes-service`](solutions/kubernetes-service/README.md) | solution | a private GKE Autopilot cluster, a workload's identity and a bucket |
| [`data-landing-zone`](blueprints/data-landing-zone/README.md) | blueprint | a landing bucket, a curated bucket and a BigQuery dataset |
| [`private-ai-docs`](blueprints/private-ai-docs/README.md) | blueprint | the parts for an app that answers questions about documents |

## What holds for every item

- **Sign-in.** No key and no password is stored. The pipeline signs in from GitHub as the deploy
  identity, and workloads sign in as their own service accounts. People get read access only.
- **The people the factory gives read access can read the project's logs, but not the data.** So
  nothing secret belongs in a log.
- **Names.** Never change `name` after the first run.
- **Removal.** What holds data is protected, so ask the platform team before you take an item out.
  A bucket is only kept while it holds something: an empty one is removed.
- **Grants** add one member and leave the others alone. There are two exceptions:
  [`object-store`](modules/object-store/README.md) and
  [`boundary`](solutions/boundary/README.md#state-bucket) empty the two "legacy" reader roles of
  their buckets, and [`data-landing-zone`](blueprints/data-landing-zone/README.md#who-else-can-reach-the-data)
  sets the whole list of who may use its dataset.
- **APIs.** Each item turns on the APIs it uses and leaves them on.
- **Labels.** The boundary's tags are labels on what takes labels. Folders, service accounts, grants
  and policies take none, and neither does what an app makes inside a cluster.

## When you upgrade

After a release that changes `boundary`, run it on **every existing boundary**. An older one has its
state bucket open to the project's viewers until then. Each run must succeed, and a viewer must then be
unable to read the state. (`boundary`)

`boundary` 0.1.1 changes the trust: only GitHub's own runners may sign in. It takes only the
`deploy_subject` that the factory writes from 0.2.0 on, and 0.1.0 refuses that one, so upgrade both
together. The provider's condition changes in place, and the team's deploys fail until the team uses
the new release of the deploy workflow. (`boundary`)

## What a live test must prove

Work from the top: later checks depend on earlier ones. Each line ends with the item it belongs to,
which has the details under "Not proven live". Where nothing is said about a failure, the fix is not
known.

Use a test organization, a test billing account and invented data. In every item's apply, also see
that **a second plan shows no change**. APIs, new service accounts and grants take a while to work
everywhere, so a first apply may fail: it must succeed on a second.

### 1. Before the first use, on paper

**Not done.** Google's pages could not be reached while these items were written, and 0.1.0 was released
with these checks open. Do them before the first use of gcp. No cloud resource is needed.

- [ ] Compare the 21 permission names in `denied`, in
  [`solutions/boundary/roles.tf`](solutions/boundary/roles.tf), with Google's page
  [Permissions supported in deny policies](https://docs.cloud.google.com/iam/docs/deny-permissions-support).
  Every name must be there. *If one is not:* follow
  [the check](solutions/boundary/README.md#before-a-release-check-the-deny-list). (`boundary`)
- [ ] Look up the two GKE roles:

  ```sh
  gcloud iam roles describe roles/container.developer
  gcloud iam roles describe roles/container.defaultNodeServiceAccount
  ```

  Neither may change a cluster, the project's access or anything `boundary` denies, or read storage.
  *If one does:* replace it in `boundary`'s `grantable_roles` and in
  [`kubernetes-service`](solutions/kubernetes-service/README.md). (`boundary`, `kubernetes-service`)
- [ ] Find `log_min_error_statement` and `log_error_verbosity` in Google's list of Cloud SQL flags for
  PostgreSQL 17, with the values `panic` and `terse`. Known so far: benchmark guides for Cloud SQL list
  `PANIC` and `TERSE` among the values; Google's own list was not seen. *If a value is not allowed:* change the flag in
  [`modules/postgres`](modules/postgres/README.md#finding-errors) and what the READMEs and notes say
  about the log. (`postgres`)

### 2. The deny policy, custom roles, grant condition and state bucket

First [`foundation`](solutions/foundation/README.md#not-proven-live) and
[`account`](solutions/account/README.md#not-proven-live), so that there is a project. Then
[`boundary`](solutions/boundary/README.md#not-proven-live). Everything later runs as the deploy
identity it makes.

First-time setup:

- [ ] In the project the factory's identity runs from, enable the factory's list of APIs and
  `workloadidentity.googleapis.com`. Give the applying identity `roles/iam.denyAdmin` on the
  organization. Both must be enough for the three runs below. (`account`, `boundary`, `foundation`)

`foundation`:

- [ ] Run it. Folders are made, and each policy is set on a folder right after the folder. *If a policy
  fails:* apply again. (`foundation`)
- [ ] Move a folder and its policies to a new path with `terraform state mv` and the company spec. The
  plan must remove nothing. Change `org.parent_id` on an `existing` tree: the top folders move in place.
  (`foundation`)

`account`:

- [ ] Run it for one environment, with a Shared VPC network. The project is made and attached, the
  seven policy guardrails come back as written, and `enforced_by` is filled. *If a plan keeps showing a
  change:* spell that policy as Google returns it. (`account`)
- [ ] The request for the Cloud Run service agent makes it, its three roles are enough, and 60 seconds
  is long enough for the service agents and default service accounts to exist. *If a grant fails:*
  apply again, and lengthen the wait. (`account`)
- [ ] The default service accounts no longer have `roles/editor`. *If one does:* take the role away by
  hand. (`account`)
- [ ] Turn App Engine's API on and make the app: its default service account has no `roles/editor`.
  *If it has:* see that the project's policy `iam.automaticIamGrantsForDefaultServiceAccounts` is in
  force, and take the role away by hand. (`account`)
- [ ] The custom role `factoryBillingReader` is made, though `account` does not enable the IAM API in
  the project, and a group with only it can see the project's costs. (`account`)
- [ ] With `public_ip` `denied`, try a VM with an external address, a public Cloud SQL instance, an
  external load balancer, an external forwarding rule and a Cloud Run service with ingress `all`. Each
  is refused. A Private Service Connect endpoint is not. *If the endpoint is refused:* narrow the
  protocol forwarding or load balancer policy. (`account`)
- [ ] Each other guardrail refuses its case: a resource in another region, a public bucket, a service
  account key, an HMAC request. What the README lists as still open is indeed open. (`account`)
- [ ] An audit log entry arrives in the bucket of `log_destination`, and the sink's writer can do
  nothing but create objects there. Note whether that writer is shared by all sinks of the project.
  BigQuery's Data Access entries arrive without being turned on. (`account`)

`boundary`:

- [ ] Run it. Google accepts the deny policy with all 21 permissions, and both custom roles,
  `factoryModelUser` and `factoryEndpointUser`. *If the deny policy gets error 400:* see the check in
  step 1. A new service account must be usable in grants and the policy at once: *if it "does not
  exist"*, apply again. (`boundary`)
- [ ] Sign in from a GitHub workflow with the expected subject: it works. From another branch,
  repository or environment, or a runner of one's own, it is refused. *If the right one is refused:*
  compare the token's `sub` with `deploy_subject`. (`boundary`)
- [ ] As the deploy identity, try each row of
  [What it may not do](solutions/boundary/README.md#what-it-may-not-do). All are refused, and turning an
  API **on** works. (`boundary`)
- [ ] As the deploy identity, grant each of the nine roles, `factoryModelUser` by its full name
  included: it works. Grant `roles/owner`, `roles/storage.objectViewer` or
  `roles/aiplatform.user`: refused. *If `factoryModelUser` is refused:* spell it in the condition as
  Google names it. (`boundary`)
- [ ] As the deploy identity, create, list and delete a bucket, and use one. All work. Read, change or
  delete the state bucket's settings: refused. *If creating or listing fails:* change the condition on
  `roles/storage.admin`. (`boundary`)
- [ ] Run Terraform with the `gcs` backend as the deploy identity: state is written, locked and
  unlocked with no right on the bucket itself. (`boundary`)
- [ ] As a user with only `roles/viewer`, try to read the state: refused, also on a bucket made before
  the two legacy roles were emptied. A bare binding with no member removes the role. (`boundary`,
  `object-store`)
- [ ] As the deploy identity, delete a state object with all its versions. Soft delete still gives it
  back. (`boundary`)
- [ ] With `identity_keys` `denied`, an HMAC key that the deploy identity makes for itself can't be
  used. (`boundary`, `account`)
- [ ] As the deploy identity, attach `factory-deploy` to a VM. By
  [Known limits](solutions/boundary/README.md#known-limits) this works: confirm it, and that the deny
  policy holds for code on that VM. (`boundary`)
- [ ] With `iam.allowedPolicyMemberDomains` set, the deploy identity can't grant a role to, or share a
  resource with, an outsider. (`boundary`)
- [ ] Remove a boundary's contents and make them again within 30 days: the workload identity pool has to
  be restored first. (`boundary`)

### 3. The network and Private Service Connect

With a Shared VPC subnet in the boundary's region, Private Google Access on, and private DNS for
`run.app`, `storage.googleapis.com` and `<region>-aiplatform.googleapis.com`. See
[`postgres`](modules/postgres/README.md#not-proven-live) and
[`container-service`](modules/container-service/README.md#not-proven-live).

- [ ] Apply `api-postgres`. The deploy identity makes the address and the endpoint with use of the
  subnet and `factoryEndpointUser` alone. *If the forwarding rule is refused:* grant the permission the
  error names, probably `compute.networks.use` on the host project, in a narrow custom role. *If
  Service Directory refuses:* add the permission it names to `factoryEndpointUser`. (`postgres`,
  `boundary`)
- [ ] Cloud SQL accepts the endpoint made by this project in the host project's network. (`postgres`)
- [ ] The service agent's grants from `account` are enough for Cloud Run to use the subnet.
  (`container-service`, `account`)
- [ ] From the network, `url` answers a caller with an ID token. From the internet it does not. Without
  a token, or as someone not in `callers`, it is refused. *If network callers are refused as
  external:* check the DNS route and how the service sends its traffic. (`container-service`)

### 4. Each example

#### [`api-postgres`](solutions/api-postgres/README.md)

- [ ] The deploy identity may grant `roles/run.invoker` on the service, and the company's organization
  policies let each kind of caller in. (`container-service`)
- [ ] The app signs in to the database with its token, directly over TLS, with
  `sslmode=verify-ca`. Note what the certificate names, and which token scope is enough. *If sign-in
  fails:* check that the user exists as `DATABASE_USER`; a condition-free `roles/cloudsql.instanceUser`
  must be there. (`postgres`)
- [ ] Try a condition on `roles/cloudsql.instanceUser` that names the instance. If signing in still
  works, add it. (`postgres`)
- [ ] The app's user holds `cloudsqlsuperuser`, creates its tables and runs
  `CREATE EXTENSION` for `vector` and `pg_trgm` with no database flag. Record whether it can make
  users with a password. (`postgres`)
- [ ] Cause a unique violation and a syntax error. The database's log has the message, with no
  statement, detail, hint or context. A `roles/viewer` user can read that log and the app's. (`postgres`)
- [ ] A connection without TLS is refused. (`postgres`)
- [ ] An image from a repository in another project deploys once Cloud Run's service agent has
  `roles/artifactregistry.reader` there. A service name of the longest length is accepted, and an app
  that takes four minutes to start still starts. (`container-service`)
- [ ] Deploy an image that fails to start, then a good one. The second run repairs it.
  (`container-service`)
- [ ] Remove the item by [the order given](modules/postgres/README.md#removing-a-database-on-purpose),
  running each `gcloud` command. Every run fails or succeeds as written, a backup made by hand is still
  there at the end, and Google refuses to delete a database in use. Note where the last backup is
  stored. (`postgres`)

#### [`vm-backup`](solutions/vm-backup/README.md)

- [ ] Apply in a few regions. Zone `b` has the machine types, the image family exists, and Google takes
  the backup window, a `backup_days` of 7 and one of 365. *If the link to the plan fails:* run again.
  *If a region has no zone `b`:* the zone needs a setting. (`vm-backup`)
- [ ] After the first night there is a snapshot, in the region and with the boundary's labels, and a
  backup, with no grant to the vault's agent. (`vm-backup`)
- [ ] Make the two grants and restore from a backup and from a snapshot, by the steps given. Both work.
  With `cloud_init` set, see whether the script runs again on the restored VM, and whether the
  `--metadata` flag stops it. *If it runs:* keep the warning. (`vm-backup`)
- [ ] `cloud_init` runs once. Change `size` and `subnet`: the VM is changed, not made anew. (`vm-backup`)
- [ ] Delete the VM by hand and run the pipeline. See in the console whether the new VM is still in the
  backup plan. *If it is not:* the README must say so. (`vm-backup`)
- [ ] A user with only `roles/viewer` can read neither the disk, a snapshot nor a backup. (`vm-backup`)
- [ ] Remove it by the steps given. The vault refuses deletion while it holds backups or a data source,
  `--ignore-inactive-datasources` deletes an empty one, and the project has a lien until then.
  (`vm-backup`)

#### [`kubernetes-service`](solutions/kubernetes-service/README.md)

- [ ] Apply with the host project's GKE API on and two secondary ranges. The rights from `account` and
  use of the subnet are enough, the plan can read the project's number as the deploy identity, and the
  bucket grant works after the cluster. *If the cluster is refused for a permission:* grant the one
  named in `account` or `boundary`. (`kubernetes-service`, `account`)
- [ ] Nodes run as the nodes' service account, and pull Google's images. (`kubernetes-service`)
- [ ] From a runner in `api_clients`, as a deployer, `kubectl apply` and `helm install` work. Note what
  is refused, such as Kubernetes roles. With `api_clients` empty, note who still reaches the control
  plane, and from which regions. From the internet nothing does. (`kubernetes-service`)
- [ ] A pod with the named namespace and service account reads and writes the bucket; another pod
  cannot. (`kubernetes-service`)
- [ ] A `roles/viewer` user sees the cluster's objects and pod logs, but no secrets and nothing in the
  bucket. (`kubernetes-service`)
- [ ] An external `Service` is refused and shows why in its events. An internal one works once the
  network team has made the firewall rules; note which rules. A company policy against Private Service
  Connect does not stop the control plane's address. (`kubernetes-service`)
- [ ] Remove it by the steps given, with the two `gcloud` commands. (`kubernetes-service`)

#### [`data-landing-zone`](blueprints/data-landing-zone/README.md)

- [ ] Apply with one identity in each list. The deploy identity's roles are enough, and Google keeps
  the dataset's list of access as written, with project owners as the only owner. *If a plan keeps
  showing a change:* write the entry as Google returns it. (`data-landing-zone`)
- [ ] The ingest identity adds a file and can't read or replace it. The transform identity loads it
  into a table. *If the load fails for `storage.buckets.get`:* check what
  `roles/storage.bucketViewer` holds. The reader queries the table. (`data-landing-zone`)
- [ ] A `roles/viewer` user reads no file and no row. (`data-landing-zone`, `object-store`)
- [ ] A dataset with tables and a bucket with files refuse deletion. Get back a deleted file and a
  dropped table, and remove the item by the steps given. (`data-landing-zone`)

#### [`private-ai-docs`](blueprints/private-ai-docs/README.md)

- [ ] **First:** as the app, name a `gs://` file of a bucket it can't read, the state bucket included,
  in a call to a model, and ask for output to such a bucket. Both must fail. *If either works:* treat it
  as open access to every bucket Google's agent reaches, and do not release `factoryModelUser` until
  there is a fix. (`private-ai-docs`, `boundary`)
- [ ] With `factoryModelUser`, generating, streaming and embedding work from Cloud Run over Private
  Google Access. Each row of "It does not allow" is refused. Note which error means what.
  *If a needed call is refused:* add its permission to the role. (`private-ai-docs`, `boundary`)
- [ ] The app creates the extension, the table and the index, with 1536 dimensions, one text in each
  request, and counts tokens. Note how long a request may take. (`private-ai-docs`)
- [ ] Only an identity in `ingest_identities` can load documents, and the app reads them. A
  `roles/viewer` user reads the app's logs, request URLs included, and no document.
  (`private-ai-docs`)
- [ ] Check in Google's pages where the region's models process prompts, what is cached and kept, and
  whether `gcp.restrictEndpointUsage` refuses the global endpoint. (`private-ai-docs`)
- [ ] Remove it by the steps given. (`private-ai-docs`)

### 5. What the modules add on their own

- [ ] A bucket name already held elsewhere fails the apply with a clear message. (`object-store`)
- [ ] An identity with a short name gets its hash, and `project_roles` outside `boundary`'s list is
  refused when applied. (`workload-identity`)
