# kubernetes-service

A private Kubernetes cluster on EKS Auto Mode, in the company's network, with a cloud identity and a
bucket for one workload. AWS runs the nodes, volumes and load balancers. This item stops at the cloud
side: what runs in the cluster is your app's job.

**Nobody can deploy into it until you set `deployers` and `api_clients`**, and GitHub's own runners never
can. See [Deploying into it](#deploying-into-it).

| Setting | Meaning | Default |
|---|---|---|
| `name` | keeps two uses in one boundary apart. [Never change it](#changing-it-later) | `cluster` |
| `namespace`, `service_account` | the workload that gets the cloud identity. Neither has to exist yet | `default`, `app` |
| `kubernetes_version` | aws only: such as `1.36`. See [Kubernetes versions](#kubernetes-versions) | none: AWS's default |
| `api_clients` | aws only: private IPv4 ranges that may reach the cluster's API | `[]` |
| `deployers` | aws only: ARNs of the roles, in this account, that may deploy into `namespace` | `[]`: nobody |

| Output | Meaning |
|---|---|
| `cluster_name` | name of the cluster |
| `cluster_endpoint` | address of its API. The name also resolves outside the network, to private addresses |
| `workload_identity` | ARN of the role the workload's pods get |
| `backend_storage` | name of the bucket the workload may read and write |

It creates the cluster, a role each for the cluster, its nodes and the workload, the bucket
(`object-store`), a security group for the API, and the log group `/aws/eks/<cluster>/cluster` with every
control plane log, kept for 90 days. The roles come from `workload-role`, the cluster's name from `names`.
AWS encrypts everything in the Kubernetes API, secrets included, with a key of its own.

## What the network team does first

- Share **private** subnets in two zones, all in one VPC, or the plan stops. In a subnet with a way in from
  the internet, nodes would ask for a public address, which the guardrail `public_ip` refuses.
- Leave room: EKS wants at least 6 free addresses in each subnet, better 16, and **every pod takes one**.
- Switch on DNS resolution and DNS host names in the VPC.
- Give the subnets a way to ECR, S3, STS, EC2 and EKS, through a NAT gateway or VPC endpoints. Without
  internet access, pod identity also needs the endpoint `com.amazonaws.<region>.eks-auth`.
- Let the ranges in `api_clients` reach the subnets on port 443.

Subnet tags: EKS finds the subnets for a load balancer by the tag `kubernetes.io/role/internal-elb = 1`.
Tags that the subnets' owner sets are not visible in your account, so tagging there does not help. **Name
the subnets instead**, as [below](#load-balancers-and-volumes). The cluster and its nodes need no tag.

## Deploying into it

You need both a way in and access.

**The way in.** Run `kubectl` or Helm on a runner inside the company's network, and put its range in
`api_clients`. That opens port 443 of the cluster's API to the range, and nothing else.

**Access.** Name the runner's role in `deployers`. Until then nobody can deploy.

- A deployer gets AWS's access policy `AmazonEKSEditPolicy`, in `namespace` alone: enough to deploy, and the
  smallest AWS has for it. The next one up, Admin, could also hand out rights in the namespace.
- **A deployer can run pods as the workload**, and so use its bucket, and can read the namespace's secrets.
- `deployers` takes roles of this account only. Refused: the factory's roles, the company's under `/company/`,
  AWS's own, those that people sign in with, and the administrator roles that the `boundary` item protects, such
  as `OrganizationAccountAccessRole` and `AWSControlTowerExecution`. People's read-only access to the account
  gives none in the cluster.
- A deployer cannot make namespaces, storage classes or ingress classes. The platform team makes those, once
  ([how it gets in](#how-the-platform-team-gets-in)). `default` is there from the start, so with it you can
  deploy at once.
- **The pipeline gets no access entry in the cluster.** It makes the cluster and needs no way into it. EKS
  could also make whoever creates the cluster its administrator. That is off: no resource would show it, and
  it cannot be changed later. Its role could still add an entry for itself through AWS's API, so whoever
  controls the pipeline can reach the cluster.
- Terraform leaves access entries that others add alone. They go with the cluster.

### How the platform team gets in

For the one-time steps (a namespace, a `StorageClass`, an `IngressClass`, Pod Security labels, clearing up
before a removal) the platform team makes itself an access entry, as `FactoryAdmin`, which may call
`eks:CreateAccessEntry`. `<role>` is the role it then uses `kubectl` with, from a machine inside the network
whose range is in `api_clients`:

```sh
aws eks create-access-entry --region <region> --cluster-name <cluster> \
  --principal-arn arn:aws:iam::<account>:role/<role>
aws eks associate-access-policy --region <region> --cluster-name <cluster> \
  --principal-arn arn:aws:iam::<account>:role/<role> \
  --policy-arn arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy --access-scope type=cluster
```

Afterwards, take the access away again:

```sh
aws eks delete-access-entry --region <region> --cluster-name <cluster> \
  --principal-arn arn:aws:iam::<account>:role/<role>
```

**A runner on `vm-backup`** needs, beside its `instance_identity` in `deployers`:

- the range of its subnet in `api_clients`: the VM's own rules let it out, but the cluster's must let it in
- a way to GitHub, which the network must give, plus `kubectl`, the AWS CLI and the runner software
- a kubeconfig written by hand. `aws eks update-kubeconfig` needs `eks:DescribeCluster`, which the VM's role
  does not have. The server is the output `cluster_endpoint`. Someone who may read the account runs
  `aws eks describe-cluster` and copies the certificate, which is not secret. For signing in, the file calls
  `aws eks get-token --cluster-name <cluster> --region <region>`, which needs no right.

## The workload's identity

Pods that run as `service_account` in `namespace` get the role `workload_identity`, through EKS Pod
Identity. The AWS SDKs pick it up by themselves; the service account needs no annotation. The role reads,
writes and deletes objects in `backend_storage` and can do nothing else. It cannot remove old versions, which
stay for 30 days.

**Whoever may make pods in that namespace can use this identity**, every one of `deployers` included.

**Pods share nodes.** A pod with `hostNetwork` or `privileged` reaches its node's role and the other pods on
its node, whatever their namespace. So a deployer is held to `namespace` in the Kubernetes API, not on the
node. The platform team should enforce Pod Security on the namespace, which refuses such pods:

```sh
kubectl label namespace <namespace> pod-security.kubernetes.io/enforce=baseline
```

## Load balancers and volumes

- **Load balancers must be internal** while `public_ip` is `denied`: AWS refuses any other. Always say so,
  and name the subnets. On a `Service` of type `LoadBalancer`:

  ```yaml
  metadata:
    annotations:
      service.beta.kubernetes.io/aws-load-balancer-scheme: internal
      service.beta.kubernetes.io/aws-load-balancer-subnets: subnet-0abc, subnet-0def
  ```

  For an `Ingress`, in the `IngressClassParams`, which the platform team makes: `scheme: internal` and `subnets.ids`.
- **Volumes** need a `StorageClass`, which the platform team makes, with the provisioner `ebs.csi.eks.amazonaws.com`. Set the
  parameter `encrypted: "true"`: while `encryption_at_rest` is `required`, AWS refuses a request for an
  unencrypted volume. Nodes' own disks are always encrypted.
- Load balancers, volumes and nodes do not carry the boundary's tags: AWS's policies for Auto Mode do not
  allow tags of your own.

## Kubernetes versions

- Without `kubernetes_version`, a new cluster gets AWS's default version, and later runs leave the version
  alone. AWS still upgrades it when the version's standard support ends, about 14 months after its release.
- With it, raise it one minor version at a time. The API stays up. Auto Mode then replaces the nodes one
  after another, and pods move: give each app more than one replica and a pod disruption budget.
- **Raise a set version before its standard support ends.** AWS upgrades the cluster then, the plan asks to
  go back, and EKS refuses a rollback unless the cluster's upgrade policy is `EXTENDED`, which this item never
  sets. So **every run fails** until you raise the setting to the version the cluster runs, or above.
- **Do not lower a set version.** Within 7 days of your own upgrade EKS accepts it: that is a real rollback,
  which replaces the nodes and moves pods again. Later it refuses, and runs fail until the setting is raised.
- The cluster never enters extended support, which costs extra. A version already there cannot be used for a
  new cluster.
- Check your manifests for APIs that a version removes before you raise it.

## Changing it later

**Never change `name`.** The plan stops, since the cluster would be replaced. For another name, add a second
use, move the workload, then [remove the first](#removing-it).

| Change | What happens |
|---|---|
| `kubernetes_version`, raised | upgraded in place. Nodes are replaced and pods move, as above |
| `kubernetes_version`, lowered | within 7 days of your own upgrade, a rollback that replaces the nodes. Otherwise EKS refuses, and the run fails |
| `kubernetes_version`, taken out | nothing |
| `namespace`, `service_account` | the identity moves. The old workload loses its access to the bucket. Restart the new one's pods, which get it only when they start. The bucket and its data stay. Deployers can deploy into the new namespace only |
| `api_clients` | takes effect at once, nothing restarts |
| `deployers` | the same. Add at the end of the list: moving a role within it can fail with `already in use`. Run again then |
| the boundary's subnets | changed in place, inside the same VPC |

The cluster's addresses for Kubernetes services are AWS's choice, from `10.100.0.0/16` or `172.20.0.0/16`,
and cannot be changed. Pods cannot reach a company network that uses the same range.

## Removing it

The cluster has deletion protection, so a run that removes it fails. **That failed run has already taken
away the workload's role and identity, the deployers' access entries and the rules for `api_clients`.** So pods
lose the bucket, deployers have no access, and the network path to the API is gone. Put the use back and apply:
all of this returns.

1. The platform team does this step, because it needs access to every namespace, while the use is still in the
   spec: it [makes itself an access entry](#how-the-platform-team-gets-in). In the cluster, delete every
   `Service` of type `LoadBalancer` and every `Ingress`, then every
   `PersistentVolumeClaim` whose data you no longer need. Wait until the load balancers and volumes are gone.
   AWS removes the nodes with the cluster, and says it removes the load balancers of Auto Mode too, but
   **never the volumes**: they stay and cost money.
2. Copy out what you need from the bucket and stop the workload.
3. People have no write access, so the platform team does this step too, as `FactoryAdmin`. It empties the
   bucket, all old versions included, or its removal fails at the end. Then it switches the protection off:

   ```sh
   aws eks update-cluster-config --region <region> --name <cluster> --no-deletion-protection
   ```

4. Take the use out of the app spec and run the pipeline. No other run may come between: while the use is in
   the spec, a run switches the protection on again.
5. Look for leftovers: volumes, load balancers and security groups tagged `eks:eks-cluster-name = <cluster>`.

**Do not delete the cluster by hand.** Plans keep working, but while the use is in the spec the next run makes
a new, empty cluster in its place.

Switching the protection off, step 4, the failed run, putting the use back and a cluster deleted by hand were
tried with the real provider against a stand-in for AWS with an empty bucket, not against AWS.

## Not proven live

What AWS does here comes from its documentation, read as search excerpts, and partly from memory. To check in
a real account:

- **Auto Mode under the factory's limits.** It makes instance profiles, nodes, volumes and load balancers as the
  cluster's role, so the permissions boundary and the guardrails bind it. Neither names an action that Auto Mode is
  known to need. Not confirmed: that its requests for load balancers always carry the scheme, and those for
  encrypted volumes the encryption, where the guardrails look for them.
- that Auto Mode works in shared subnets as it does in a VPC of the account's own, load balancers included
- that EKS sends the account's ID when it takes on the cluster's role, which the role's trust asks for
- that `AmazonEKSComputePolicy` lets the cluster's role pass a node role with a name of our own
- that `FactoryAdmin` and the pipeline may make access entries. No guardrail names that action.
- the rollback rules under [Kubernetes versions](#kubernetes-versions)
- what a `hostNetwork` or privileged pod reaches on an Auto Mode node
- what `AmazonEKSEditPolicy` allows, which is partly from memory
- that a deployer whose role is deleted and made again must be taken out of `deployers` and put back, since
  EKS remembers the old role, as its documentation says
