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

It enables the APIs `cloudresourcemanager`, `iam`, `iamcredentials`, `storage` and `sts`, and leaves
them on.

## State bucket

- Private, in the boundary's region, with versioning and 30 days of soft delete.
- The deploy identity has `roles/storage.objectUser` on it. It can delete objects, which writing and
  unlocking state need, and old versions too. Soft delete keeps all of them for 30 days.
- No rule deletes old versions, so they add up. They are small.
- A plan that would destroy the bucket stops (`prevent_destroy`). Taking the whole module out of the
  root is not stopped by that, but Google refuses to delete a bucket that still holds objects.
- Whoever may read the project's storage may be able to read the state, which can hold secrets.

## Who can sign in

The workload identity pool `github` holds one provider, `github`. It accepts a token only from
GitHub, made for this provider, whose subject equals `deploy_subject`. No key is stored.

The full subject is longer than the 127 bytes Google allows, so the provider's condition checks it.
Google itself sees `<repository ID>:<environment>`, and only that principal may act as the service
account `factory-deploy`. This last grant is made after the deny policy.

## What the deploy identity may do

These roles on the project: `aiplatform.user`, `artifactregistry.admin`, `backupdr.admin`,
`bigquery.admin`, `cloudsql.admin`, `compute.instanceAdmin.v1`, `compute.loadBalancerAdmin`,
`container.admin`, `iam.serviceAccountCreator`, `iam.serviceAccountDeleter`,
`iam.serviceAccountUser`, `run.admin` and `serviceusage.serviceUsageAdmin`.

Two more have a condition:

- `storage.admin`, except on buckets whose name starts with the state bucket's. So a team can't
  manage a bucket of its own called `<state_bucket>-something` either.
- `resourcemanager.projectIamAdmin`, to grant and remove only `cloudsql.client`,
  `cloudsql.instanceUser`, `aiplatform.user`, `storage.objectViewer`, `storage.objectUser`,
  `bigquery.dataEditor`, `bigquery.jobUser`, `logging.logWriter` and `monitoring.metricWriter`. An
  item whose workload needs another role adds it here in the same change. Google probably allows ten
  at most in one condition.

On the network's host project it has `compute.networkUser` on each subnet, and nothing else.

## What it may not do

The deny policy `factory-deploy` holds for this one service account. A denial wins over every role.

| Denied | Would one of its roles allow it? |
|---|---|
| who may use a service account; changing or disabling one; making keys | no |
| workload identity pools and their providers | no |
| changing or deleting custom roles, such as `factoryBillingReader` | no |
| log sinks | no |
| organization policies | no |
| turning APIs off | yes, `serviceUsageAdmin` |

Where the answer is no, the policy is a second lock, for a role added later or by hand. So is this
module's test, which holds the full list of roles. Deleting the deny policy itself is not denied,
but none of its roles allows it.

APIs can't be turned off because turning Compute Engine off and on may make its default service
account again, with `roles/editor` in an older organization. The deploy identity could use that.

## Known limits

Whoever controls the team's repository, or gets code into its pipeline, can still do this:

- **Run as any service account of the project.** `iam.serviceAccountUser` covers the whole project.
  - It can attach `factory-deploy` itself to a VM, a Cloud Run service or a job. Code there then has
    the deploy identity's rights without GitHub, the workflow or an approval, and keeps them after
    `deploy_subject` changes. The rights are the same, and so are the denials.
  - **So put no stronger service account in the project.** Set
    `iam.automaticIamGrantsForDefaultServiceAccounts` in the company's policies, so that no default
    service account gets `roles/editor`.
- **Perhaps change the state bucket through Vertex AI.** `aiplatform.user` may start custom training
  jobs. By default their code runs as a Google service agent of the project. Security researchers
  found in 2024 that this agent could create, delete, read and write all of the project's buckets.
  The deny policy and the condition on `storage.admin` do not cover the agent. Any workload that is
  granted `aiplatform.user` could do the same.
- **Give the nine roles to anyone**, outsiders too: the condition checks the role, not who gets it.
  `storage.objectViewer` on the project includes the state. It can also share its own buckets,
  datasets, images and services. The organization policy `iam.allowedPolicyMemberDomains` limits
  who can be given access.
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

- **That a deny policy accepts each permission on the list.** Google supports only some. If it
  refuses one, the apply fails with error 400 before anyone can sign in. A permission that no role
  allows can then be taken off the list.
- What Google's roles hold. It can change them at any time.
- Both conditions, on `storage.admin` and `projectIamAdmin`, and that creating and listing buckets
  still works under the first.
- GitHub's subject format, and the sign-in as a whole.
- That a new service account can be used at once in grants and in the deny policy. If one fails
  because the account does not exist, apply again.
- That the bucket's soft delete can't be got around with `storage.objectUser`.
- Everything under "Known limits", "Before the first run" and "Changing and deleting".
