# gcp/boundary

What goes inside one app environment's project: the bucket for the team's Terraform state, and the
deploy identity that the team's pipeline runs as. The factory runs it for every boundary, after
`account`; teams are not offered it.

| Input | Meaning |
|---|---|
| `boundary` | `cloud_id` is the project, `region` is where the state is kept, `env` must match `deploy_subject` |
| `deploy_subject` | the one GitHub token subject that may deploy |
| `network` | the Shared VPC network whose subnets the deploy identity may use. Null for none, and `subnets` may be empty |
| `state_bucket` | the exact name of the state bucket |
| `guardrails`, `log_destination`, `tags` | not used here: `account` applies the first two, and the root's provider sets the tags as default labels |

Outputs: `state` (`bucket`, and `prefix`, which is `apps/`) and `deploy_identity` (`deploy_as`, the
service account's email; `auth`, `oidc`; `provider`, the provider's full name).

If anything they rest on fails, the trust, the deny policy, a role or a grant, both outputs stay as
the last complete run left them. In a new boundary they are missing, so it is not handed on. In an
older one they look the same after a failed run as after a good one, because an email and a bucket
name do not change. **So the pipeline must not publish a handoff after a failed apply.** Apply again
first.

It enables the APIs `cloudresourcemanager`, `iam`, `iamcredentials`, `storage` and `sts`, and leaves
them on.

## State bucket

- Private, in the boundary's region, with versioning and 30 days of soft delete.
- The deploy identity has `roles/storage.objectUser` on it. It can delete objects, which writing and
  unlocking state need, and old versions too. Soft delete keeps all of them for 30 days.
- Google gives what is in a new bucket to everyone with `roles/viewer` on the project, through the
  roles `storage.legacyBucketReader` and `storage.legacyObjectReader` on the bucket. Both are left
  with nobody, also on a bucket made before, and before the deploy identity is granted. So **the
  people the factory gives read access cannot read the state.** This takes a binding, which also
  removes anyone added to these two roles by hand.
- The owners and editors of the project keep their "legacy" owner roles on the bucket. The factory
  gives nobody `roles/editor`.
- The deploy identity needs neither of the two roles. `roles/storage.objectUser` lets it list, read,
  write and delete objects, which is what Terraform's `gcs` backend does, and it holds no basic role,
  so it never had them.
- No rule deletes old versions, so they add up. They are small.
- A plan that would destroy the bucket stops (`prevent_destroy`). Taking the whole module out of the
  root is not stopped by that, but Google refuses to delete a bucket that still holds objects.
- Whoever holds a role on the whole project that reads objects can read the state, which can hold
  secrets.

## Who can sign in

The workload identity pool `github` holds one provider, `github`. It accepts a token only from
GitHub, made for this provider, whose subject equals `deploy_subject`. No key is stored.

The subject ends in `runner_environment:github-hosted`, so a job on a runner of the team's own cannot
sign in. Such a machine could skip every check of the workflow.

The full subject is longer than the 127 bytes Google allows, so the provider's condition checks it.
Google itself sees `<repository ID>:<environment>`, and only that principal may act as the service
account `factory-deploy`. This last grant is made after the deny policy and the two custom
roles.

## What the deploy identity may do

These roles on the project: `artifactregistry.admin`, `backupdr.admin`,
`bigquery.admin`, `cloudsql.admin`, `compute.instanceAdmin.v1`, `compute.loadBalancerAdmin`,
`container.admin`, `iam.serviceAccountCreator`, `iam.serviceAccountDeleter`,
`iam.serviceAccountUser`, `run.admin` and `serviceusage.serviceUsageAdmin`.

It also holds a custom role made here, `factoryEndpointUser`, for Private Service Connect endpoints.
Google lists each endpoint in Service Directory, as whoever makes the endpoint. The role holds
`servicedirectory.namespaces.create` and `.delete`, `servicedirectory.services.create` and `.delete`,
and nothing else, and the deploy identity can't grant it to anyone. The Service Directory API must be
on too: the item that makes the endpoint turns it on, as `gcp/postgres` does, not this module.

Two more have a condition:

- `storage.admin`, except on the state bucket and what is in it.
- `resourcemanager.projectIamAdmin`, to grant and remove only `cloudsql.client`,
  `cloudsql.instanceUser`, `factoryModelUser`, `bigquery.dataEditor`, `bigquery.jobUser`,
  `logging.logWriter`, `monitoring.metricWriter`, `container.defaultNodeServiceAccount` and
  `container.developer`. An item whose workload needs another role adds it here in the same change.
  Google probably allows ten at most in one condition. No role that reads storage is on the list: on
  the project it would read the state too, so an item grants it on its own bucket.

On the network's host project it has `compute.networkUser` on each subnet, and nothing else.

### Calling models

`projects/<project>/roles/factoryModelUser` is made here, always, for apps that call Vertex AI models.
It holds `aiplatform.endpoints.predict` and nothing else. Nobody gets `roles/aiplatform.user`: it can
start custom training jobs, whose code runs by default as a Google service agent of the project.
Security researchers found in 2024 that this agent could create, delete, read and write all of the
project's buckets, the state bucket included. A team that trains models needs a change here.

## What it may not do

The deny policy `factory-deploy` holds for this one service account. A denial wins over every role.

| Denied | Would one of its roles allow it? |
|---|---|
| who may use a service account; changing or disabling one; making keys | no |
| workload identity pools and their providers | no |
| changing or deleting custom roles, such as `factoryBillingReader` and the two made here | no |
| log sinks | no |
| organization policies | no |
| turning APIs off | yes, `serviceUsageAdmin` |

Where the answer is no, the policy is a second lock, for a role added later or by hand. So is this
module's test, which holds the full list of roles. Deleting the deny policy itself is not denied,
but none of its roles allows it.

APIs can't be turned off because turning Compute Engine off and on may make its default service
account again, with `roles/editor` in an older organization. The deploy identity could use that.

One result: an item's service account can't be changed once it is made, not even its display name or
description. The apply fails. Leave them as they are, or make a new account.

### Before a release: check the deny list

Google supports only some permissions in deny policies, and this list has not been compared with
Google's yet: Google's pages could not be reached, and 0.1.0 was released with the check open. **Do it
before the first use of gcp**, together with the other [checks on paper](../../README.md#1-before-the-first-use-on-paper).
Do it again each time the list changes:

1. Compare each name in `denied`, in `roles.tf`, with Google's page
   [Permissions supported in deny policies](https://docs.cloud.google.com/iam/docs/deny-permissions-support).
2. If a name is not there, take it out of `denied` and of the test `deny`, and list it here as "not
   granted by any role". First make sure of that: look the permission up in each role that the test
   `roles` lists. `services.disable` and `consumerpolicy.update` are in `serviceUsageAdmin`. If one
   of those is not supported, that role must be replaced.

Not granted by any role, and not deniable: none known yet.

## Known limits

Whoever controls the team's repository, or gets code into its pipeline, can still do this:

- **Run as any service account of the project.** `iam.serviceAccountUser` covers the whole project.
  - It can attach `factory-deploy` itself to a VM, a Cloud Run service or a job. Code there then has
    the deploy identity's rights without GitHub, the workflow or an approval, and keeps them after
    `deploy_subject` changes. The rights are the same, and so are the denials.
  - **So put no stronger service account in the project.** `account` keeps the default service accounts
    from getting `roles/editor` by themselves,
    [with a policy and a one-time removal](../account/README.md#default-service-accounts).
  - The same goes for GKE nodes and BigQuery scheduled queries: each can run as any service account
    of the project.
- **Perhaps read other buckets through a model.** A call to a model can name a file as `gs://...`. By
  one unofficial report, Google's service agent reads that file, not the caller. Then an app with
  `factoryModelUser` could read private buckets it has no access to, the state bucket included. A
  call that writes its output to a bucket may have the same flaw.
- **Give the nine roles to anyone**, outsiders too: the condition checks the role, not who gets it.
  `container.developer` lets its holder run anything in every GKE cluster of the project, as any
  workload there. The organization policy `iam.allowedPolicyMemberDomains` limits who can be given
  access.
- **Share what the project holds**: buckets, datasets, services, and disks, snapshots and images with
  all the data on them. The same organization policy limits who with.
- **Leave access behind.** Whatever it granted to outsiders stays after `deploy_subject` changes, or
  the team loses the repository. If that happens, look through the access of the project and of its
  buckets, datasets, images, disks, snapshots and services.
- **Change which Data Access logs the project writes.** That setting is part of the project's access
  policy, and the condition probably lets it through. It can't change where logs go.
- **Break its own boundary**: delete any service account, `factory-deploy` included, or the state
  objects. A new account of the same name has no rights. Run `boundary` again to repair it.

## Before the first run

The factory's applying identity needs `roles/iam.denyAdmin`, which Google grants only on the
organization. `roles/owner` on the project is not enough.

## Changing and deleting

Google keeps a deleted workload identity pool for 30 days, and its name with it. After removing the
boundary's contents, restore the pool before creating them again.

## Not proven live

The tests use a simulated provider. Known from documentation, secondary sources or memory only:

- **That a deny policy accepts each permission on the list.** If Google refuses one, the apply should
  fail with error 400, before anyone can sign in. See [the check](#before-a-release-check-the-deny-list).
- That Google names the custom role in full, as `projects/<project>/roles/factoryModelUser`, when it
  checks which roles are being granted. If it does not, granting it fails.
- That `aiplatform.endpoints.predict` is enough to call a model, and what a call that names a bucket
  can read and write.
- That the four permissions of `factoryEndpointUser` are what an endpoint needs, and that Google
  accepts them in a custom role.
- What Google's roles hold. It can change them at any time. By search results and memory,
  `container.defaultNodeServiceAccount` writes logs, metrics and their metadata and reads metrics,
  and `container.developer` works on the objects inside clusters, their secrets included, but can't
  change a cluster or an access rule of the project. Look both up before the first use.
- That `storage.admin` can make HMAC keys for any service account of the project, `factory-deploy`
  included. Where `identity_keys` is `allowed`, such a key would reach the state objects from
  anywhere, without GitHub. Where it is `denied`, Google refuses those keys.
- Both conditions, on `storage.admin` and `projectIamAdmin`, and that creating and listing buckets
  still works under the first.
- GitHub's subject format, and the sign-in as a whole. GitHub's documentation lists the claim
  `runner_environment`, but does not say that a subject may hold it. If GitHub refuses it, sign-in
  fails; nothing opens.
- That a new service account can be used at once in grants and in the deny policy. If one fails
  because the account does not exist, apply again.
- What the "legacy" roles of a new bucket hold, that a binding with no member removes a role, and
  that Terraform's `gcs` backend needs no permission on the bucket itself. The real provider was run
  against a local stand-in for Google's APIs, on a bucket that had the roles: nothing was replaced,
  and a second plan was empty.
- That the bucket's soft delete can't be got around with `storage.objectUser`.
- Everything under "Known limits", "Before the first run" and "Changing and deleting".
