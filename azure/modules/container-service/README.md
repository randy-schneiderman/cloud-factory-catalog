# container-service

One container on Azure Container Apps, for the company network only.

| Input | Meaning |
|---|---|
| `context`, `resource_group` | where it is made |
| `name` | the resource part of the names |
| `image`, `port`, `health_path` | the container, the port it listens on, and the path that answers when it is healthy |
| `size` | `small` 0.5 vCPU and 1 GiB, `medium` 1 vCPU and 2 GiB, `large` 2 vCPU and 4 GiB |
| `variables` | environment variables. Never a secret. Default none |
| `identity_id` | resource ID of the managed identity the app runs as |
| `registry_server` | host name of the Azure container registry the image is in, such as `acme.azurecr.io`. Default none: the image can be pulled without signing in |
| `app_subnet_id` | a subnet delegated to `Microsoft.App/environments`, at least `/27`. **Nothing else may use it**, not even another copy of this module |
| `network_id` | the network in which the app's address is looked up |

Output: `url`.

**It may need an exception for the `public_ip` guardrail.** By Microsoft's documentation, Azure makes a
public address for outgoing traffic, also for an internal environment, in the managed group below. If the
account's policy refuses it, no environment can be made. Terraform's provider has no setting to do without.
Not tried live: try it before you rely on it. The address lets nobody in.

## Who can reach it

- **The company network, and what is connected to it.** The environment has a private address only, and
  public access is off, whatever the `public_ip` guardrail says.
- **Nobody has to sign in.** Container Apps lets every caller on the network through. The app must check
  its callers itself if it needs to.
- HTTPS only, with a certificate from Azure. Plain HTTP is redirected.
- In Azure's words the app's ingress is "external". That means from outside the environment, not from
  the internet.

## Its address

Azure makes up a domain for each environment, such as `<random>.eastus.azurecontainerapps.io`. The module
makes a private DNS zone for exactly that domain, with one record for all names in it, and links it to the
network.

- **Why it may link a zone to the company's network:** Azure makes the domain unique to this one environment.
  So the zone answers for this app's name only, and hides no name of the company or of another item. No zone
  of the company is touched. The company cannot make the zone beforehand, since the domain is not known before
  the environment exists.
- **The right it takes:** whoever runs this needs `Microsoft.Network/virtualNetworks/join/action` on the
  network. In the boundary's own subscription the deploy identity's role holds it, as long as `boundary` does
  not take it away. For a network in another subscription, the network team must have given it.
- **A network with DNS servers of its own does not see the zone** unless they forward
  `azurecontainerapps.io` to Azure's resolver. The network team sets that up. The same goes for networks
  that are only connected to this one.

## How it runs

- Outgoing traffic leaves through the subnet, by the routes of the company's network. If those have none to
  the internet, the image's registry must be reachable another way.
- **A private image** comes from an Azure container registry, given in `registry_server`. The app signs in to
  it as its own identity, which needs the role `AcrPull` there. The module does not grant it. Other private
  registries do not work. Without `registry_server`, the image must be one that can be pulled without signing
  in.
- A registry with a firewall or a private address must be reachable from the app's subnet. One that gives
  rights per repository does not go by `AcrPull` (from memory only): its owner gives the identity
  `Container Registry Repository Reader`.
- The app has four minutes to start. After that, three failed health checks in a row, 30 seconds apart,
  restart it. So `health_path` should not fail just because a database is away.
- With no requests it runs no copy, and the first request waits for one to start. At most 10 run at once.
- Container Apps sets `IDENTITY_ENDPOINT`, `IDENTITY_HEADER` and names that start with `CONTAINER_APP_`.
  They are refused in `variables`. It does not set `PORT`.
- Names follow the naming pattern in lower case, with double hyphens made single. The app's is cut to 32
  characters.

## Releases that fail

- A **first** deployment that fails half-way leaves an app that is not in Terraform's state. Every later run stops
  at "already exists" until someone who may delete it has run `az containerapp delete`.
- A **later** release that cannot pull its image leaves the old revision serving, and the next run says "no
  changes": release a new tag or digest.
- **A green run does not show that the new version serves.** Compare the app's `latestRevisionName` with its
  `latestReadyRevisionName` (`az containerapp show`), or look at `az containerapp revision list`.
- A new grant of `AcrPull` takes minutes to work: who calls the module waits between the grant and the module.

From documentation or memory only.

## Logs

**Who can watch them:** `Reader` cannot open the live stream. That takes a role such as
`Container Apps Operator` (from a web search, not tried). With `Reader` one sees the app, its revisions and their
health, and its metrics, not what it writes.

The app's output goes to Azure Monitor, which **keeps nothing until a diagnostic setting on the environment
says where to**. The deploy identity may not make one. The platform team does, by hand or with a company
policy. Until then there is only the live stream. Sending logs straight to a Log Analytics workspace would
need the workspace's shared key.

## The managed resource group

Azure makes a group for the environment's load balancer. It is named by the pattern, with `_managed` at the
end, so that it can be told apart. The account's policy refuses a group without the required tags: Azure
copies the environment's tags to it. What is in it is Azure's own; Terraform cannot tag it directly.

## Not proven live

The tests use a simulated provider. The real provider, against a stand-in for Azure, applies this and then
finds nothing to change. Known from documentation or memory only:

- whether the account's policy refuses the public outgoing address
- that Azure copies the tags to the managed group in time for the policy that requires them
- that the deploy identity may link the zone, also when the network's group has a lock
- that a profile environment accepts the subnet, and that no other can share it
- how probes, scaling to zero and the redirect behave
- pulling from a private registry, and how soon after the grant it works

It calls [`names`](../names/README.md) by relative path: when that changes, give this module a new version.
