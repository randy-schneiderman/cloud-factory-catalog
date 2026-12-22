# gcp/account

One app environment's project: empty, in its folder, with the seven guardrails, read access for
people, audit logs and use of the company's network. The factory runs it for every boundary; teams
are not offered it.

| Input | Meaning |
|---|---|
| `boundary` | `id` becomes the project ID and name, `place_id` is its folder. `existing_id` must be null: supplied subscriptions are for azure |
| `access` | which groups may read the project, and as what |
| `org` | only `billing_id` is used: the billing account that pays |
| `guardrails` | plain values, exceptions already applied |
| `log_destination` | `storage.googleapis.com/<bucket>`. Required when `audit_logs` is `central` |
| `network` | the Shared VPC network and at least one of its subnets, or null |
| `tags` | not used here: the root's provider sets them as default labels |

Outputs: `cloud_id` (the project ID), `admin_role` (always null) and `enforced_by`. If a guardrail's
policy or the audit logs' grant could not be made the first time, `cloud_id` and `enforced_by` stay
empty, so the project is not handed on.

## Guardrails

Each is an organization policy on the project where Google has one for it. They are in place before
the network and all APIs but Compute Engine, which the provider itself
[enables earlier](#default-service-accounts).

| Guardrail | Policy | What gets past it |
|---|---|---|
| `allowed_regions` | `gcp.resourceLocations`, with `in:<region>-locations` for each region | [see below](#what-allowed_regions-does-not-cover) |
| `public_ip` = `denied` | `compute.vmExternalIpAccess`, denied for all; `sql.restrictPublicIp` | It stops external addresses on VMs and public addresses on Cloud SQL, nothing else. An external load balancer, a reserved address, a public Cloud Run URL and a public GKE control plane are all still possible |
| `public_storage` = `denied` | `storage.publicAccessPrevention` | It covers Cloud Storage only. A BigQuery dataset can still be opened to everyone, and a signed URL still works |
| `identity_keys` = `denied` | `iam.disableServiceAccountKeyCreation`, `iam.disableServiceAccountKeyUpload` | It stops service account keys. Cloud Storage HMAC keys and API keys are still possible |
| `encryption_at_rest` | none: Google encrypts everything stored, and it can't be turned off | Nothing. It does not mean the company holds the keys |
| `audit_logs` = `central` | none: a log sink, [below](#audit-logs) | Whoever may change the project's sinks. `boundary` must not give the deploy identity that right |
| `required_tags` | none | Nothing in the cloud checks it, so `enforced_by` says `pipeline` |

`enforced_by` is `cloud` for a value the policies above hold, and `pipeline` for `required_tags` and
for any value that restricts nothing: `allowed`, `optional` or `local`.

- **Existing resources.** The policies stop new resources. By Google's documentation, resources
  outside the regions and Cloud SQL instances with a public address stay when a policy arrives
  later. So when an exception ends, look for what was made under it.
- **Delay.** A new policy can take minutes to work everywhere.
- **The same constraint above the project.** The project's policy replaces it. Merging would also
  allow the regions the folder allows. It also means a stricter list on a folder does not hold
  here, so put the strict list in `allowed_regions`.
- **An exception** removes the policy from this project only. If a folder or the organization sets
  the constraint too, it then applies, and the exception has no effect. Google sets some, such as
  the one on service account keys, by default for newer organizations.

### What `allowed_regions` does not cover

- Services that are not on Google's list of those that support the constraint.
- Global resources, such as networks, access rules and global load balancers.
- Where a service processes data, as opposed to where it keeps it: a global Vertex AI endpoint, for
  instance.
- Resources that were there before.

The groups hold a region and its zones only. So multi-regions such as `us` and `eu` are refused,
and so are resources whose location counts as `global`, such as a secret replicated automatically.

### Default service accounts

In an older organization, a project's default Compute Engine service account gets
`roles/editor` by itself, and every VM may use it. No guardrail here stops that. This module
can't: the provider enables the Compute Engine API while it makes the project, to remove the
default network, before any policy can be set on it. Set
`iam.automaticIamGrantsForDefaultServiceAccounts` in the company's own `policies`, on the top
places. Google sets it by default for organizations made since May 2024.

## Access

| Role | On the project |
|---|---|
| `reader` | `roles/viewer` |
| `auditor` | `roles/iam.securityReviewer` |
| `billing_reader` | the custom role `factoryBillingReader`, holding `billing.resourceCosts.get`. Made only when used |

Every grant adds one member and leaves the others alone.

## Audit logs

With `central`, the sink `factory-audit` sends every Cloud Audit Log of the project to the bucket in
`log_destination`. Its writer, a Google service agent of this project, may create objects there and
nothing else.

Google writes Data Access logs only for services where they are turned on, and this module turns on
none. Logs from before the sink are not sent.

## Network

The project is attached to the Shared VPC host project named in `network.id`. Three of Google's
service agents for this project get `roles/compute.networkUser` on each subnet: Google APIs, GKE
and Cloud Run. GKE's also gets `roles/container.hostServiceAgentUser` on the host project.

The company makes the host project and enables the GKE API there if clusters are to use it.

## Project ID

Project IDs are unique worldwide, and a deleted project keeps its ID. If the ID is taken, the apply
fails while creating the project with Google's error 409, "already exists". No suffix is added. Pick
another boundary ID, or restore the deleted project if it is yours.

## Deleting

`deletion_policy = "PREVENT"` stops Terraform from deleting the project, but only when it gets to
it. **A destroy, or a change of `boundary.id`, first removes the guardrails, access and audit sink,
and then fails at the project.** If a plan shows the project being destroyed or replaced, do not
apply it. If it happened, apply the unchanged configuration again.

## Not proven live

The tests use a simulated provider, and the real provider was run against a local stand-in for
Google's APIs only. From documentation, not from a real organization:

- **The Cloud Run service agent.** Google's documentation says it is made when something is first
  deployed to Cloud Run, not when the API is enabled. The module enables the API and waits 60
  seconds, as for the others. If the agent is still missing, the apply fails at its subnet grant,
  with the guardrails in place. Create it with
  `gcloud workload-identity service-agents generate`, then apply again.
- Whether Cloud Run needs more. Google's documentation also asks for `roles/compute.networkViewer`
  on the host project when the grant is on a subnet.
- That 60 seconds is long enough for the other two agents.
- That `billing.resourceCosts.get` alone shows costs. Google's documentation names
  `resourcemanager.projects.get` with it.
- Everything in the column "What gets past it".
