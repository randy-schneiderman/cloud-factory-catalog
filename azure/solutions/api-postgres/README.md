# azure/api-postgres

An API in a container on Azure Container Apps, with its own PostgreSQL database. Both are on the company
network only.

| Setting | Meaning | Default |
|---|---|---|
| `image` | your app's container image | required |
| `registry` | azure only: resource ID of the Azure container registry `image` is in, if it is private | none: the image can be pulled without signing in |
| `app_subnet` | azure only: name of a subnet delegated to `Microsoft.App/environments`. **Each use needs one to itself** | required |
| `name` | keeps two uses in one boundary apart. Never change it | `api` |
| `port` | the port your app listens on | 8080 |
| `health_path` | answers when your app is healthy | `/health` |
| `variables` | environment variables. Never a secret | `{}` |
| `size` | `small`, `medium` or `large`, for the app and the database | `small` |
| `backup_days` | how long backups are kept, 7 to 35 | 7 |
| `high_availability` | a standby database in another zone. Needs `size` `medium` or `large` | `false` |
| `subnet` | azure only: name of the subnet for the database's address. Not `app_subnet` | the network's first one |
| `private_dns_zones` | azure only: map of zone name to resource ID. Give `privatelink.postgres.database.azure.com`, unless your company registers private endpoints itself | `{}` |

| Output | Meaning |
|---|---|
| `url` | the API's address |
| `database_host`, `database_name` | the database |
| `service_identity` | object ID of the managed identity the app runs as, for granting it roles |

Built from [`container-service`](../../modules/container-service/README.md),
[`postgres`](../../modules/postgres/README.md) and
[`workload-identity`](../../modules/workload-identity/README.md). Their READMEs have the details.

## Before you use it

- **The boundary may need an exception for `public_ip`.** Azure may give the app's environment a public
  address for outgoing traffic, which the guardrail's policy may refuse.
  [More](../../modules/container-service/README.md). Not tried live.
- The network team provides, in the boundary's network, a subnet of at least `/27` delegated to
  `Microsoft.App/environments` for each use, and another subnet for the database's address.
- The database's address has to get into DNS: through `private_dns_zones`, where the deploy identity also
  needs rights on the zone, or by the company's own automation.
- A network with its own DNS servers has to forward names to Azure's resolver, or `url` is not found.
- The resource providers `Microsoft.App`, `Microsoft.ContainerService`, `Microsoft.DBforPostgreSQL`,
  `Microsoft.ManagedIdentity` and `Microsoft.Network` are registered, as [here](../../README.md).
- Ask the platform team for a diagnostic setting if the app's
  [logs](../../modules/container-service/README.md#logs) should be kept.
- The item links a private DNS zone of its own to the network, for the app's name only.
  [Why, and which right it takes](../../modules/container-service/README.md#its-address).

## A private image

Set `registry`, and start `image` with the registry's login server, such as `acmeorders.azurecr.io/orders:1`.
The app pulls as its own identity, without a password. The registry must be reachable from `app_subnet`.

**The registry is in the boundary's subscription:** the item grants the identity `AcrPull` on it, and waits
2 minutes before the app, since a new grant takes minutes to work. It waits only in a run that makes or changes
that grant.

**It is in another subscription:** the pipeline may not grant anything there, and there is no identity to grant
to before the first run. In this order no run fails:

1. Release a public image, without `registry`. It must listen on `port` and answer `health_path`. Microsoft's
   sample `mcr.microsoft.com/azuredocs/containerapps-helloworld:latest` should do with `port: 80` and
   `health_path: /` (from memory only), and the app's subnet must reach it. It runs as the database's
   administrator, so use only an image you trust. The database is still empty.
2. Ask the registry's owner to grant `AcrPull` to the output `service_identity`:

   ```sh
   az role assignment create --role AcrPull --scope <registry> \
     --assignee-object-id <service_identity> --assignee-principal-type ServicePrincipal
   ```

3. Some minutes later, release your own `image` with `registry`, and `port` and `health_path` as your app has
   them.

A removal by mistake that stopped at the database [keeps the identity](#removing-it), and so the grant. After a
removal that was finished, the identity is a new one, and the owner grants again.

These commands were not run, and no pull was tried live.

## When a deployment fails

- **The very first one stops half-way at the app** (an image that cannot be pulled, or that does not answer in
  time): Azure has the app, Terraform's state has not, so every later run stops at "already exists". The team
  has only `Reader`. The platform team deletes the half-made app, then the pipeline runs again:

  ```sh
  az containerapp list --subscription <cloud_id> --resource-group <group> --query "[].name" --output tsv
  az containerapp delete --subscription <cloud_id> --resource-group <group> --name <app>
  ```

- **A later release could not pull its image**, for example because the grant came too late: the old revision
  goes on serving, and the next run says "no changes". Release a new tag or digest.

`<group>` is the naming pattern with this use's `name` in it, such as `acme-orders-dev-api`. Not tried live, and
these commands were not run.

## Is the new version serving?

A green run does not show it. Both names must be the same:

```sh
az containerapp show --subscription <cloud_id> --resource-group <group> --name <app> \
  --query "{latest:properties.latestRevisionName, ready:properties.latestReadyRevisionName}"
az containerapp revision list --subscription <cloud_id> --resource-group <group> --name <app> --all \
  --query "[].{revision:name, health:properties.healthState, state:properties.runningState}" --output table
```

`Reader` is enough for both. From memory only, and not run.

## Who sees what

With `Reader`, the team sees the app's settings, its revisions and their health, its metrics and Azure's activity
log. It does **not** see what the app writes: the live log stream takes more than `Reader`, such as the role
`Container Apps Operator` (from a web search, not tried), which the platform team would grant. Logs are kept only
with a [diagnostic setting](../../modules/container-service/README.md#logs); then whoever can read the place it
sends them to reads them there.

## What your app must do

- Come as an image for `linux/amd64`, with a tag or digest of its own for every release. A new image under the
  same tag deploys nothing.
- Listen on `port`, and answer `health_path` within four minutes of starting. Do not let that path fail
  because the database is away, or the app is restarted for it.
- **Check its callers itself.** Everyone on the company network can call it, without signing in.
- Connect to the database with these variables, which `variables` may not hold:

  | Variable | Value |
  |---|---|
  | `DATABASE_HOST` | the server's name. The port is 5432 |
  | `DATABASE_NAME` | `postgres` |
  | `DATABASE_USER` | the name of the app's managed identity |
  | `DATABASE_AUTH` | `entra` |
  | `AZURE_CLIENT_ID` | the identity's client ID. Azure's client libraries read it |

- **Sign in with an Entra token, not a password.** For example, in Python:

  ```python
  import os
  import certifi
  import psycopg
  from azure.identity import DefaultAzureCredential

  credential = DefaultAzureCredential()  # finds the identity through AZURE_CLIENT_ID

  def connect():
      # For every new connection: a token runs out.
      token = credential.get_token("https://ossrdbms-aad.database.windows.net/.default").token
      return psycopg.connect(
          host=os.environ["DATABASE_HOST"], dbname=os.environ["DATABASE_NAME"],
          user=os.environ["DATABASE_USER"], password=token,
          # Checks the certificate and the server's name. certifi holds the roots Azure's servers need.
          sslmode="verify-full", sslrootcert=certifi.where())
  ```

  The server's certificate chains to `DigiCert Global Root G2` or `Microsoft RSA Root Certificate Authority
  2017` (by Microsoft's documentation). Both are in `certifi`, which comes with `azure-identity`. Another client
  needs a root certificate file with both. Not tried against a real server.
- Try again if the first sign-in is refused: a new identity can take minutes to be known.
- Log its own database errors, without private data: a failed query's statement is not in the server's log. The
  first line of an error is, and can quote a bad value, so use bound parameters.
  [More](../../modules/postgres/README.md#the-servers-log).
- Make its own tables. The database is empty, and only the app can sign in to it. It is the server's
  [administrator](../../modules/postgres/README.md#the-app-is-the-administrator): it can drop everything, and
  serving requests and changing tables have the same rights.
- Expect up to 10 copies at once. Size connection pools for that, and guard migrations that run at start
  against each other.

## Changing it later

| Setting | What a change does |
|---|---|
| `name` | **never change it.** It would mean new, empty resources, so the plan fails |
| `image`, `port`, `health_path`, `variables` | starts a new revision of the app. The old one serves until the new one is healthy |
| `registry` | starts a new revision of the app. In the boundary's subscription the run grants and waits 2 minutes first; elsewhere the registry needs the grant [first](#a-private-image) |
| `size` | a new revision of the app, and a restart of the database |
| `backup_days` | nothing restarts |
| `high_availability` | adds or removes the standby. The database stays up |
| `app_subnet` | **replaces the app and its environment.** The app is down meanwhile, and `url` changes. The data stays |
| `subnet` | replaces the database's private address. The app cannot reach the database until DNS has the new one |
| `private_dns_zones` | adding or removing the database's zone does the same |

The table's replacements were seen in plans of the real provider. What restarts is from documentation and
memory.

## Removing it

**This needs the platform team. Ask it first.** Taking the item out of the app spec deletes the app and its
`url`, then the run fails at the database server: the account's policies refuse to delete it. The data is safe,
and the app's identity is kept, so after a mistake putting the item back and running again is enough. To finish
the removal, the platform team makes a last copy and exempts that one server, then the pipeline runs again.
[The whole order, and what to do after a mistake](../../modules/postgres/README.md#removing-it-on-purpose).

Not proven live. The tests use a simulated provider; each module's README lists what is known from
documentation or memory only.
