# gcp/kubernetes-service

A private Kubernetes cluster, GKE Autopilot, on the company network. One workload in it gets a cloud
identity and a bucket. What runs in the cluster is the app's job: this item makes no Kubernetes
objects.

| Setting | Meaning | Default |
|---|---|---|
| `pods_range` | gcp only: name of the subnet's secondary range for pods | required |
| `services_range` | gcp only: name of the subnet's secondary range for Kubernetes services | required |
| `name` | keeps two uses in one boundary apart | `cluster` |
| `namespace` | Kubernetes namespace of the workload | `default` |
| `service_account` | Kubernetes service account of the workload | `app` |
| `subnet` | gcp only: name of the subnet to use | the first in the boundary's region |
| `api_clients` | gcp only: private address ranges that may reach the control plane, beside the cluster itself | `[]` |
| `deployers` | gcp only: who may deploy into the cluster | `[]`: nobody but the deploy identity |

| Output | Meaning |
|---|---|
| `cluster_name` | the cluster. It is in the boundary's region |
| `cluster_endpoint` | the control plane's private address, as `https://<address>` |
| `workload_identity` | the workload as an IAM principal, for grants elsewhere |
| `backend_storage` | name of the bucket |

Built from [`workload-identity`](../../modules/workload-identity/README.md), for the nodes, and
[`object-store`](../../modules/object-store/README.md), and it names the cluster with `gcp/names`.

## Before you use it

The network team, in the network's host project:

- enables the GKE API
- gives the subnet two secondary ranges, one for pods and one for services. **Give each cluster two of
  its own.** The plan looks both up and stops if one is missing, before anything is made. The size of
  the pod range limits how many nodes the cluster can have
- turns on Private Google Access for the subnet. In a Shared VPC GKE does not do that itself, and
  without it, or Cloud NAT, nodes can't fetch even Google's own images

`gcp/account` gives Google's service agents their rights on the subnets and the host project.

## Deploying into the cluster

The control plane has a private address only. **GitHub's own runners can't reach it.** The factory's
pipeline makes the cluster from anywhere, since that goes through Google's API. **Nobody can put an app
in it until you name who may.** That takes two things:

1. **A runner on the company network**, or connected to it, in the same region as the cluster. Its
   address range goes in `api_clients`:

   ```yaml
   api_clients:
     - 10.8.0.0/24
   ```

   Only ranges within `10.0.0.0/8`, `172.16.0.0/12` and `192.168.0.0/16` are accepted. The network
   and its firewall must let the traffic through too. With an empty list only the cluster's own nodes
   and pods get to the control plane.
2. **An identity with rights in the cluster**, which goes in `deployers`:

   ```yaml
   deployers:
     - serviceAccount:acme-orders-dev-runner@acme-orders-dev.iam.gserviceaccount.com
   ```

   Each is `serviceAccount:` and a service account's email, or one `principal://` of a workload
   identity pool. People, groups, domains and `principalSet://` are refused: no person gets write
   access. Another item's output, such as `instance_identity`, is the email alone, so `serviceAccount:`
   goes before it.

The obvious runner is a VM from `gcp/vm-backup` with your CI's runner program on it: its
`instance_identity` goes in `deployers` and its `private_ip`, with `/32`, in `api_clients`. It needs a
way out to GitHub, such as Cloud NAT, from the network team. The platform team registers the runner with
your CI: nobody in the team can sign in to that VM, and its `cloud_init` must not hold the token.

On such a runner:

```sh
gcloud container clusters get-credentials <cluster_name> --region <region> --project <project> --internal-ip
```

### What a deployer can do

Each gets `roles/container.developer`. Google grants that on the project, so:

- **It counts for every cluster in the boundary**, also those that do not name it. Two uses that name
  the same deployer share one grant: see [Changing it later](#changing-it-later).
- It can change and read what is in the cluster, Kubernetes secrets included. It can't change or delete
  the cluster.
- **It can run pods as the workload**, so it reaches `backend_storage` too.
- Whoever gets code onto the runner has all of this.

**The people the factory gives read access can read the project's logs, but not the data.**
Your pods' output is in those logs. The bucket is closed to them. Reading it always needs sign-in, but
it is not limited to the company network.

### Who else can act in the cluster

| Who | What |
|---|---|
| the project's viewers, whom the factory gives read access | see the cluster and its objects, but no secrets |
| the deploy identity | everything, through `roles/container.admin`. Only the factory's deploy workflow can sign in as it |
| the platform team | what its own rights on the project allow. This item gives it none |

All of them need a way to the control plane's address too, except to see the cluster in Google's own
API.

### No way in from the internet

GKE also gives every cluster a DNS name that answers on the internet, behind an IAM sign-in. It would
let GitHub's runners in, and anyone else with stolen credentials. So it is closed to users here, and
no setting opens it.

## The workload's identity

Pods that run as `service_account` in `namespace` may read, write and delete objects in
`backend_storage`, and nothing else. No key and no annotation is needed: make the Kubernetes service
account and use Google's client library, which finds the sign-in by itself.

- Whoever can start pods in that namespace can use the identity. Use a namespace of its own.
- **The identity belongs to the project, not to one cluster.** With two clusters in a boundary, the
  same namespace and service account in the other one has the same rights. So give each use its own
  `namespace` or `service_account`.
- For more rights, use `workload_identity` as the member of a grant.

## Images

Nodes pull images as their own service account, `<name>-nodes` through the naming pattern, cut to 30
characters. It has `roles/container.defaultNodeServiceAccount`, which writes logs and metrics, and no
access to any registry. The owner of the registry grants it `roles/artifactregistry.reader` on that one repository. Find its email with:

```sh
gcloud container clusters describe <cluster_name> --region <region> --project <project> \
  --format="value(autoscaling.autoprovisioningNodePoolDefaults.serviceAccount)"
```

Nodes have no way to the internet, so images on Docker Hub and other outside registries work only if
the network team offers Cloud NAT. Copy them to Artifact Registry instead.

## Letting others reach your app

With `public_ip` `denied`, Google refuses every external load balancer in the project. In the cluster
that means a `Service` of type `LoadBalancer` without the annotation below, an `Ingress` of the default
class, and Gateways of an external class. They are accepted by Kubernetes, get no address, and show
the refusal in their events.

| Use | Needs from the network team |
|---|---|
| `Service` of type `LoadBalancer` with `networking.gke.io/load-balancer-type: "Internal"` | firewall rules |
| `Gateway` of class `gke-l7-rilb`, or `Ingress` of class `gce-internal` | firewall rules, and a proxy-only subnet in the region |

**Firewall rules.** GKE makes the cluster's own rules through the host project's GKE service agent. For
load balancers and their health checks it needs rights on the host project that nobody has given it, on
purpose: firewall rules stay with the company. So the network team makes those rules. `kubectl
describe` on the `Service`, `Ingress` or `Gateway` usually shows which one is missing. The other way is
theirs to choose: a custom role for this project's GKE service agent,
`service-<project number>@container-engine-robot.iam.gserviceaccount.com`, on the host project, with
`compute.networks.updatePolicy` and `compute.firewalls.create`, `.delete`, `.get`, `.list` and
`.update`. That covers every firewall rule of the host project.

A public website needs an exception for `public_ip`. The cluster itself stays private then too.

## What is fixed

- **Upgrades:** the regular release channel. Google upgrades the control plane and the nodes at any
  time of day: there is no maintenance window. Run more than one replica, with a disruption budget.
- **Encryption:** Google encrypts everything stored, Kubernetes secrets included. There is no second
  layer with a key of the company's own.
- **Client certificates** are not issued.
- **Logs** of the system and of your apps go to the project's Cloud Logging.
- **No backup** of what is in the cluster, its volumes included. Keep data in the bucket, which keeps
  old and deleted objects for a while, or in a database.

## Changing it later

- **Never change `name`.** A new name means a new, empty cluster and bucket. The pipeline then fails at
  the old cluster, which is protected, and keeps failing until the old `name` is back.
- `subnet`, `pods_range` and `services_range` can't change either: the cluster would have to be made
  again, and the pipeline stops at its protection.
- `namespace` and `service_account` move the right to the bucket. The old workload loses it seconds
  before the new one gets it.
- `api_clients` and `deployers` change in place and leave the workloads running.
- **If two clusters name the same deployer** and you take it out of one, or remove that use, the other
  loses it too. Run the pipeline once more, which gives it back.

## Removing it

Ask the platform team first. Google has no deletion protection for a cluster. `deletion_protection` stops Terraform only, and so
the pipeline. No setting turns it off. So taking the item out of the app spec is not enough: **the
workload loses its right to the bucket, the deployers lose theirs, and the pipeline stops at the
cluster**, with the cluster, its nodes' account and the bucket still there. The app keeps running, but
can't reach its data. To undo it, put the item back and run the pipeline again.

To remove it for good, a team asks the platform team:

1. One of the `deployers`, while it still has its rights, or else the platform team, deletes in the
   cluster each `Service` of type `LoadBalancer`, `Ingress`, `Gateway` and
   `PersistentVolumeClaim`. Otherwise their load balancers and disks can stay, and cost money.
2. The team takes the item out of the app spec and runs the pipeline. It **fails, as it should**:
   `Cannot destroy cluster because deletion_protection is set to true`.
3. The platform team deletes the cluster and, if its data may go, empties the bucket,
   old versions too:

   ```sh
   gcloud container clusters delete <cluster_name> --region <region> --project <project>
   gcloud storage rm --all-versions "gs://<backend_storage>/**"
   ```
4. The team runs the pipeline again. It removes the rest and finishes without an error.

Do not run the pipeline between a deletion by hand and taking the item out: it would make a new, empty
cluster. A bucket that still holds anything is not deleted: the pipeline removes everything else and
fails at the bucket until it is empty.

**If the first creation fails** and Google keeps the cluster in the state `ERROR`, the next run fails
too, at the same protection. Delete the cluster with the command of step 3 and run the pipeline again.

## Not proven live

The tests use a simulated provider. The real provider was run against a stand-in for Google's APIs:
creating the cluster, a second plan without changes, changing `namespace`, the removal above, putting
the item back halfway, and a failed first creation. The `gcloud` commands were not run, only the calls
they should make. Known from documentation, secondary sources or memory only:

- That `roles/container.developer` is enough to deploy with `kubectl` and `helm`, and what it leaves
  out. It probably can't make Kubernetes roles and role bindings, so a chart that brings its own may
  fail.
- What a project viewer sees in the cluster.
- That the rights `gcp/account` gives in the host project are enough to make a cluster there, and that
  use of the subnet is enough for the deploy identity. Check this first in a live project.
- That Google uses the nodes' account for every node of an Autopilot cluster, and that its settings
  come back as written. If not, every plan shows a change.
- That the plan can read the project's number as the deploy identity. The provider reads the
  project's billing too: against the stand-in it carries on where the Cloud Billing API is off, and
  fails if that API is on and refuses.
- That Google makes the workload identity pool with the project's first cluster and refuses the grant
  on the bucket before. The grant waits for the cluster for that reason.
- Who gets to the control plane when `api_clients` is empty, and from which regions.
- What the policies behind `public_ip` refuse, how the refusal shows, and which firewall rules GKE
  leaves to the network team.
- That a policy against Private Service Connect endpoints, if the company has one, does not stop the
  control plane's private address.
- APIs, service accounts and grants take a while to work everywhere. A first apply can fail and succeed
  on a second.
