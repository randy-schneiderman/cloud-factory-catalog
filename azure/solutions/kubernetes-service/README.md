# azure/kubernetes-service

A private Kubernetes cluster, AKS, on the company network. One workload in it gets a cloud identity and a
storage account. What runs in the cluster is the app's job: this item makes no Kubernetes objects.

| Setting | Meaning | Default |
|---|---|---|
| `name` | keeps two uses in one boundary apart. Never change it | `cluster` |
| `namespace` | Kubernetes namespace of the workload and of `deployers`. Not `kube-…` | `default` |
| `service_account` | Kubernetes service account of the workload | `app` |
| `subnet` | azure only: name of the subnet for the cluster | the network's first one |
| `kubernetes_version` | azure only: minor version to stay on, such as `1.34` | Azure picks one and keeps it supported |
| `deployers` | azure only: object IDs of the identities that [may deploy](#deploying-into-the-cluster) into `namespace` | `[]`: nobody |

| Output | Meaning |
|---|---|
| `cluster_name` | the cluster. Its resource group is named the same way, or cut differently if the name is long |
| `cluster_endpoint` | the API server, as `https://<name>`. The name leads to a private address |
| `workload_identity` | client ID of the workload's managed identity |
| `backend_storage` | name of the storage account. Its container is `data` |

Built from [`workload-identity`](../../modules/workload-identity/README.md), twice, and
[`object-store`](../../modules/object-store/README.md), and it names things with
[`names`](../../modules/names/README.md).

## Before you use it

**The network team**, in the boundary's network:

- gives the subnet a route table that sends `0.0.0.0/0` to a firewall or another appliance
  (`VirtualAppliance`), or to the company's gateway (`VirtualNetworkGateway`). The cluster gets no public
  address to go out by: AKS would make one otherwise, and the `public_ip` guardrail refuses it. The plan looks
  the route up and stops without it, before anything is made
- lets through the firewall what AKS needs (Azure Firewall has the tag `AzureKubernetesService`; Microsoft
  lists the names), your image registry, `login.microsoftonline.com` and
  `<backend_storage>.blob.core.windows.net`
- keeps `100.64.0.0/16` and `100.65.0.0/16` free of anything the pods must reach. The cluster uses them for its
  pods and services. They are seen inside the cluster only, so every cluster can have the same
- leaves room in the subnet: an address for each node, one for the API server and one for each internal load
  balancer. Pods take none

**No private DNS zone is needed.** The API server's name is in public DNS and leads to its private address, so
it is found from everywhere on the network, whatever DNS servers it has. What it gives away is that private
address. A DNS server that drops public names with private addresses must let `*.azmk8s.io` through. With a zone
of the company's, the cluster's identity would need `Private DNS Zone Contributor` on it, which the deploy
identity can't grant, before the first run, when that identity does not exist.

**Who grants what:**

| Identity | Right | On | Granted by |
|---|---|---|---|
| the cluster's | `factory-subnet-join-<boundary.id>` | the subnet | this item. The network is in the boundary's subscription, so the deploy identity can |
| the cluster's | none | the route table | nobody: with these network settings AKS writes no routes |
| the workload's | `Storage Blob Data Contributor` | its storage account | this item |
| each of `deployers` | `Azure Kubernetes Service RBAC Writer` | `namespace` in the cluster | this item |
| each of `deployers` | `Azure Kubernetes Service Cluster User Role` | the cluster | this item |
| the nodes', which [every pod can act as](#every-pod-can-act-as-the-node) | `AcrPull` | your registry | [the registry's owner](#images) |

**The platform team** checks:

- the vCPU quota in the region. Two `Standard_D4s_v5` always run, eight vCPUs, and an upgrade needs four more.
  With the nodes for your pods, ask for 20 or more, 12 of them in the DSv5 family. A new subscription can have
  less
- that `Microsoft.ContainerService`, `Microsoft.Compute`, `Microsoft.Network`, `Microsoft.ManagedIdentity` and
  `Microsoft.Storage` are registered, as [here](../../README.md)

## Deploying into the cluster

The factory's pipeline makes the cluster from anywhere, through Azure's API. It can't put anything in it, and by
default nobody can. It takes two things:

1. **A runner on the company network.** GitHub's own runners can't reach the API server. AKS also has a way in
   through Azure's API, `az aks command invoke`. It would let GitHub's runners in, and anyone else with stolen
   credentials, so it is off.
2. **Its identity in `deployers`.** For a runner on [`vm-backup`](../vm-backup), that is the output
   `instance_identity`. Copy its value into the spec after that machine is made: a list in the spec can't take
   another use's output.

   ```yaml
   deployers:
     - 88888888-8888-8888-8888-888888888888
   ```

   Only managed identities and service principals are accepted, each once. Each grant is made as one to a
   service principal, so Azure should refuse the object ID of a person or a group. The identity that runs the
   pipeline is refused too.

On the runner, which needs the Azure CLI, `kubectl` and `kubelogin`:

```sh
az login --identity
az aks get-credentials --subscription <cloud_id> --resource-group <group> --name <cluster_name>
kubelogin convert-kubeconfig -l msi
```

**What a deployer can do.** In `namespace` it may change deployments, services, ingresses, secrets, service
accounts and volume claims. So it reads the namespace's secrets, and can run pods as any service account
there, the workload's included, and use its storage. It can't make namespaces, roles, custom resource types or
storage classes. It probably can't make custom resources either, those of types that add-ons or the platform
team bring included, so a Helm chart that holds one would fail (not proven live). It has nothing in other
namespaces, `kube-system` among them. Two uses have two clusters:
naming one identity in both, and taking it out of one, takes nothing from the other.

**The namespace is a limit in Kubernetes' API, not on the machines.** Pods of all namespaces share nodes. A
pod that is privileged, or uses the host's network or files, can reach its node and the other pods on it, their
tokens included. Nothing forbids such pods by default. The platform team sets this label on every namespace
that someone may deploy into. A deployer can't change it. It does not keep pods from
[the node's identity](#every-pod-can-act-as-the-node):

```sh
kubectl label namespace <namespace> pod-security.kubernetes.io/enforce=baseline
```

`restricted` is stricter still.

### Every pod can act as the node

By default any pod on AKS, not only a privileged one, can reach the machine's metadata endpoint
(`169.254.169.254`) and get a token there as the node's identity, the one that pulls images. The Pod Security
label above does not stop that. So whoever can start a pod in the cluster can use every right that identity
has: **grant it `AcrPull` only on a registry whose images every pod may read**, and nothing that not every pod
may have.

AKS has a restriction for this, IMDS restriction. It is a preview, azurerm 5.16 has no setting for it, and so
it is not on. Don't count on a network policy against a deployer instead: it can probably change the policies
of its namespace.

## Who has rights in the cluster

| Who | What |
|---|---|
| each of `deployers` | the above |
| the platform team, and everyone else | nothing, until given a role. There is no administrator's group, local account or key. `Owner` of the subscription has no right in Kubernetes' API either, but can give one |
| the deploy identity | no right in Kubernetes' API, and it can't grant itself one. It needs none |
| the workload | its storage account, not the cluster |

**The platform team's one-time steps**, such as making a namespace or setting that label:

1. Someone who may assign roles (`Owner`, `User Access Administrator` or `Role Based Access Control
   Administrator` on the subscription or above) gives the person `Azure Kubernetes Service RBAC Cluster Admin`
   on the cluster, for a while, for example through Privileged Identity Management. The factory gives people
   read access only.
2. The person, on a machine on the company network:

   ```sh
   az login
   az aks get-credentials --subscription <cloud_id> --resource-group <group> --name <cluster_name>
   kubelogin convert-kubeconfig -l azurecli
   ```
3. The role is removed again.

**What Azure does not stop.** The pipeline's identity manages the cluster through Azure's API: its role lets it
change the sign-in settings, and so open a way in for code from the team's repository, until the next run puts
them back. It can also give `Azure Kubernetes Service RBAC Writer` to any app or managed identity, since
[`boundary`](../boundary/README.md#known-limits) lets it grant that role. Its condition refuses a person or a
group (not proven live).

## The workload's identity

Pods that run as `service_account` in `namespace` can read, write and delete blobs in `backend_storage`. This
item gives that identity no other right. (Those pods, like all others, can also
[act as the node](#every-pod-can-act-as-the-node).) No key is needed:

```yaml
apiVersion: v1
kind: ServiceAccount
metadata:
  name: app
  namespace: default
  annotations:
    azure.workload.identity/client-id: <workload_identity>
```

Give the pods the label `azure.workload.identity/use: "true"` and `serviceAccountName: app`, and use one of
Azure's client libraries, with `DefaultAzureCredential`. Whoever can start pods in that namespace can use the
identity.

## Images

Nodes pull images as an identity that AKS makes. [Every pod can act as it](#every-pod-can-act-as-the-node), so
it gets `AcrPull` only on a registry whose images every pod may read. The registry's owner grants it:

```sh
az aks show --subscription <cloud_id> --resource-group <group> --name <cluster_name> \
  --query identityProfile.kubeletidentity.objectId --output tsv
```

## What is fixed

- **Nodes.** Two of `Standard_D4s_v5` for the cluster's own parts, spread over the region's zones where it has
  any. Azure adds machines for your pods and takes them away again (node auto-provisioning). Only the quota
  limits how many, unless you set limits on the `NodePool` in the cluster. To survive the loss of a zone, spread
  your replicas over `topology.kubernetes.io/zone`.
- **Sign-in.** Microsoft Entra ID with Azure roles. Local accounts are off, so there is no administrator's key.
- **The metadata endpoint is open to every pod**, which can so
  [act as the node's identity](#every-pod-can-act-as-the-node). AKS's restriction is a preview and is not on.
- **Network policies** are enforced, by Cilium. Without one, all pods can talk to each other.
- **Load balancers.** While `public_ip` is `denied`, a `Service` of type `LoadBalancer` works only with the
  annotation `service.beta.kubernetes.io/azure-load-balancer-internal: "true"`. Without it, it never gets an
  address.
- **Volumes.** Managed disks only. The driver for Azure Files is off: it makes storage accounts with shared
  keys, which `identity_keys` denies.
- **Encryption.** Azure encrypts all disks. Encryption on the host itself is not on: it needs a feature
  registered in each subscription.
- **Standard tier**, with Microsoft's promise of uptime. It costs money per hour, besides the machines.
- **Unused images** are removed from the nodes every week (image cleaner).
- **Add-ons a company's policies switch on** (Azure Policy, Defender, Container Insights, managed Prometheus)
  are left as they are by later runs.
- **No backup** of what is in the cluster, its volumes included. Keep data in the storage account or a database.
- **Logs** of the control plane are kept nowhere until the platform team adds a diagnostic setting.

## Upgrades

Upgrades run at the weekend: Kubernetes on Saturday and the machines' images on Sunday, from 08:00 to 16:00 UTC.
They move pods, so run two or more replicas, with a disruption budget.

| `kubernetes_version` | What happens |
|---|---|
| left out | Azure picks a version, and moves the cluster on so that it stays supported |
| `1.34` | the cluster stays on 1.34 and gets its fixes. **Raise it before Microsoft's support ends, about a year after release**, one minor version at a time. It can't go down |

## Changing it later

| Setting | What a change does |
|---|---|
| `name` | **never change it.** The plan fails, since the cluster would be made anew, empty |
| `subnet` | the same. Without `subnet`, so does another first subnet in the company spec: then name the old one |
| `namespace` | moves the identity, and the rights of `deployers`. The old workload loses its access within about an hour, the new one gets it at once |
| `service_account` | moves the identity, in the same way |
| `kubernetes_version` | a higher one upgrades the cluster during the run. Taking it out only lets Azure move the cluster on |
| `deployers` | nothing restarts. All of their grants are removed and made again, so a deploy that runs at that moment can fail |

## Removing it

The account's policies [refuse to delete](../account/README.md#deleting-what-holds-data) a cluster, a storage
account and its containers. So **taking the item out of the app spec makes the run fail at the cluster**. The
plan shows no sign of it. By then the run has taken away:

- the workload's sign-in. **Running pods lose the storage as their tokens run out**, and new tokens are refused,
  so the app fails some time after the run, not at once
- the rights of `deployers`, so the runner can't reach the cluster either

The cluster keeps running, with its storage account, the data and the grant on it. **Put the use back in the
spec and run the pipeline at once**: it makes the missing parts anew, and nothing in the cluster has to change.

To remove it for good:

1. The team copies what it needs. The volumes' disks and the load balancers are in the group
   `<group>_nodes`, which AKS deletes with the cluster. **The policies do not protect those disks.**
2. The platform team makes three exemptions, all before the run: one for the cluster, from `factory-keep-data`,
   and two for the storage account, from `factory-keep-data` and `factory-keep-inside`.
   [The steps](../account/README.md#deleting-what-holds-data). With the cluster's alone, the run deletes the
   cluster and then stops at the storage.
3. The team takes the item out of the spec and runs the pipeline.
4. The platform team removes `AcrPull` from the registry, and whatever else was granted by hand.

Deleted blobs can't be restored once the storage account is gone.

**If the first creation fails**, Azure may keep a failed cluster that Terraform does not know, or that it wants
to replace. The next run then says `already exists` or `Instance cannot be destroyed`. The platform team exempts
the cluster and deletes it with `az aks delete`, and the pipeline runs again.

## Not proven live

The tests use a simulated provider. The real provider was run against a stand-in for Azure: making the cluster,
a second plan without changes (also with add-ons switched on from outside), changes of `service_account`,
`namespace`, `deployers` and `kubernetes_version`, the refused `name` and `subnet`, the refused removal and
putting the item back, removal with only the cluster exempted and with all three exemptions, and a failed
creation. The commands above were not run. Known from documentation, search results or memory only:

- **That Azure can make and remove nodes under the account's policies.** The nodes are virtual machines, which
  the policies refuse to delete outside a cluster's own group. Before any use, try on a real cluster: more
  pods, so that nodes are added; fewer, so that they go; an update of the node image, which replaces them;
  and deleting the cluster with the cluster exempted, after which `<group>_nodes` must be gone too.
- That AKS gives `<group>_nodes` the cluster's tags when it makes it. The account's policy refuses a group
  without the required ones.
- That `factory-subnet-join` on the subnet is enough. Microsoft names `Network Contributor`, and node
  auto-provisioning may want to read the network itself. If nodes do not come, the platform team grants the
  cluster's identity `Reader` on the network, and on the route table.
- That node auto-provisioning works with `userDefinedRouting` and a private cluster.
- That AKS makes a working cluster where the way out is the company's gateway (`VirtualNetworkGateway`), not an
  appliance.
- That every pod can get a token as the node's identity, and that AKS's restriction of it is still a preview.
  Nor was a network policy against it tried.
- That a deployer can't make custom resources, and that it can change the network policies of its namespace.
- That AKS accepts `100.65.0.0/16` for services.
- That a minute is enough for Azure to know the grant on the subnet. If not, the creation fails, as above.
- That Azure refuses a person or a group in `deployers`, that the two roles are enough to deploy with `kubectl`
  and Helm, and that a role on a namespace works before the namespace exists.
- That Azure accepts `boundary`'s condition with the two cluster roles in it.
- That a token of the workload runs out within about an hour after the removal or a change.
- That Azure returns every setting as written. If it does not, every plan shows a change.
- The weekend's hours for nodes that Azure adds by itself, the quota of a new subscription, and which regions
  have `Standard_D4s_v5` in every zone.
