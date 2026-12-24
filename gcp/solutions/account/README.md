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
policy, the audit logs' grant or the clean-up of the default service accounts fails, `cloud_id` and
`enforced_by` stay as the last complete run left them. In a new project they are empty, so it is not
handed on. After a failed run the old claims may no longer hold, since some policies may already
have changed: apply again before using them.

## Guardrails

Each is an organization policy on the project where Google has one for it. They are in place before
the network and all APIs but Compute Engine, which the provider itself
[enables earlier](#default-service-accounts).

| Guardrail | Policies |
|---|---|
| `allowed_regions` | `gcp.resourceLocations`: `in:<region>-locations` for each region |
| `public_ip` = `denied` | `compute.vmExternalIpAccess`: denied for all VMs |
| | `sql.restrictPublicIp`: on |
| | `compute.restrictLoadBalancerCreationForTypes`: `in:EXTERNAL` denied |
| | `compute.restrictProtocolForwardingCreationForTypes`: only `INTERNAL` |
| | `run.allowedIngress`: only `internal` |
| `public_storage` = `denied` | `storage.publicAccessPrevention`: on |
| `identity_keys` = `denied` | `iam.disableServiceAccountKeyCreation` and `iam.disableServiceAccountKeyUpload`: on |
| | `storage.restrictAuthTypes`: `in:ALL_HMAC_SIGNED_REQUESTS` denied |
| `encryption_at_rest` | none: Google encrypts everything stored, and it can't be turned off. It does not mean the company holds the keys |
| `audit_logs` = `central` | none: a log sink, [below](#audit-logs) |
| `required_tags` | none: nothing in the cloud checks it |

One more policy is always there, whatever the guardrails say, and no exception lifts it:
`iam.automaticIamGrantsForDefaultServiceAccounts`, on. See
[default service accounts](#default-service-accounts).

`enforced_by` is `cloud` for a value the policies above hold, and `pipeline` for `required_tags` and
for any value that restricts nothing: `allowed`, `optional` or `local`.

- **Existing resources.** The policies stop new resources. By Google's documentation, what is
  already there stays when a policy arrives later: resources outside the regions, Cloud SQL
  instances with a public address, load balancers, forwarding rules and Cloud Run services.
  HMAC keys stay too, but stop working. So when an exception ends, look for what was made under it.
- **Delay.** A new policy can take minutes to work everywhere.
- **Changing the regions** updates the policy in place, so it never lapses.
- **The same constraint above the project.** The project's policy replaces it, except for the two
  lists of what is denied, load balancer types and HMAC. Those are merged with the policy above, and
  a denial wins, so a stricter folder still holds. Merging the others would allow what the folder
  allows too, such as its regions. So a stricter list of regions on a folder does not hold here: put
  it in `allowed_regions`.
- **An exception** removes the policy from this project only. If a folder or the organization sets
  the constraint too, it then applies, and the exception has no effect. Google sets some, such as
  the one on service account keys, by default for newer organizations.

### What `public_ip` = `denied` blocks

No new VM, Cloud SQL instance, load balancer or Cloud Run service in the project can be opened to the
internet. That also rules out:

- public websites, and webhooks that partners call
- external load balancers, also with Identity-Aware Proxy or Cloud Armor in front
- Cloud Run services with the default ingress, `all`, and with
  `internal-and-cloud-load-balancing`: a service must set `internal`

Any of these needs an exception for `public_ip`, which lifts all five policies.

Still possible:

- a GKE cluster with a public control plane
- a reserved external address that nothing uses
- the public endpoints of other managed services

### What the others leave open

- `public_storage` covers Cloud Storage. A BigQuery dataset can still be opened to everyone, and a
  signed URL still works.
- `identity_keys` covers service account keys and Cloud Storage HMAC keys. API keys can still be
  made.
- `audit_logs` holds only while nobody in the project may change its sinks. `boundary` denies the
  deploy identity that.

### What `allowed_regions` does not cover

- Services that are not on Google's list of those that support the constraint.
- Global resources, such as networks, access rules and global load balancers.
- Where a service processes data, as opposed to where it keeps it: a global Vertex AI endpoint, for
  instance.
- Resources that were there before.

The groups hold a region and its zones only. So multi-regions such as `us` and `eu` are refused,
and so are resources whose location counts as `global`, such as a secret replicated automatically.

### Default service accounts

In an older organization, a project's default service accounts, such as Compute Engine's and App
Engine's, get `roles/editor` by themselves, and every VM may use Compute Engine's.

The module puts `iam.automaticIamGrantsForDefaultServiceAccounts` on the project before the APIs it
enables. So the default account of a service that is switched on later gets no role, and whoever needs
it must grant the roles. The company does not have to set this policy itself for the boundaries' projects.

One account is older than the policy: the provider enables the Compute Engine API while it makes the
project, to remove the default network. So the module also takes the role away from the default service
accounts once their APIs are on. It does so once: it does not notice if the role is given back.

## Access

| Role | On the project |
|---|---|
| `reader` | `roles/viewer` |
| `auditor` | `roles/iam.securityReviewer` |
| `billing_reader` | the custom role `factoryBillingReader`, holding `billing.resourceCosts.get` and `resourcemanager.projects.get`. Made only when used |

Every grant adds one member and leaves the others alone.

## Audit logs

With `central`, the sink `factory-audit` sends every Cloud Audit Log of the project to the bucket in
`log_destination`. Its writer, a Google service agent of this project, may create objects there and
nothing else.

- The writer is probably shared by all sinks of the project. Then another sink in the project could
  write to the same bucket. `boundary` denies the deploy identity any change to sinks.
- When `log_destination` changes, the sink moves first. Seconds later its writer loses access to the
  old bucket and then gets it on the new one. Logs sent in between may reach neither. The project
  keeps its own copy.

Google writes Data Access logs only for services where they are turned on, and this module turns on
none. BigQuery's are always on. Logs from before the sink are not sent.

## Network

The project is attached to the Shared VPC host project named in `network.id`. Three of Google's
service agents for this project get access there:

| Service agent | On each subnet | On the host project |
|---|---|---|
| Google APIs | `roles/compute.networkUser` | |
| GKE | `roles/compute.networkUser` | `roles/container.hostServiceAgentUser` |
| Cloud Run | `roles/compute.networkUser` | `roles/compute.networkViewer` |

The first two are made with their APIs. Google makes Cloud Run's at the first deployment, which is
too late here, so the module asks for it, and gives it its usual role on the project,
`roles/run.serviceAgent`. It does this without a network too.

That request goes to `workloadidentity.googleapis.com`. It must be enabled in the project the
factory's identity runs from, as part of first-time setup. This module does not enable it.

The company makes the host project and enables the GKE API there if clusters are to use it.

## Project ID

Project IDs are unique worldwide, and a deleted project keeps its ID. If the ID is taken, the apply
fails while creating the project with Google's error 409, "already exists". No suffix is added. Pick
another boundary ID, or restore the deleted project if it is yours.

## Deleting

A plan that would destroy the project stops (`prevent_destroy`), before anything changes. A changed
`boundary.id` is such a plan.

**Taking the whole module out of the root is not stopped by that**, because the setting goes with it.
Then only `deletion_policy = "PREVENT"` is left. It keeps the project, but by then the guardrails,
the access and the audit sink are gone. If that happened, put the module back and apply.

## Not proven live

The tests use a simulated provider, and the real provider was run against a local stand-in for
Google's APIs only. From documentation, not from a real organization:

- The Cloud Run service agent: that the request makes it, with the project's number in the path as
  in Google's examples, and that its three roles are what Cloud Run needs.
- That 60 seconds is long enough for the service agents and the default service accounts to exist.
  If a grant fails for that reason, apply again.
- That the default service accounts lose `roles/editor`. The provider calls this best effort.
- That `iam.automaticIamGrantsForDefaultServiceAccounts` on the project stops the grant, also for an
  account made some time after it, such as App Engine's. From documentation and memory.
- The values of the policies, and that Google returns them as written. If it does not, every plan
  shows a change.
- Whether `public_ip` = `denied` also stops Private Service Connect endpoints. They are internal, so
  it should not.
- That the two permissions of `factoryBillingReader` are enough to see costs, and that the custom role
  can be made though this module does not enable the IAM API in the project.
- That BigQuery writes Data Access logs without being asked to.
- Everything under "What `public_ip` = `denied` blocks" and in the lists of what stays open.
