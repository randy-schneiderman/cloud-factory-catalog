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
The app pulls as its own identity, without a password.

- **The registry is in the boundary's subscription:** the item grants the identity `AcrPull` on it. If the
  registry was added to an app that already runs, the first pull can come too early. The old revision goes on
  serving. Run the pipeline again after some minutes.
- **It is in another subscription:** the pipeline may not grant anything there. The first run makes the identity
  and the database, then fails at the app. The registry's owner grants the role, then the pipeline runs again:

  ```sh
  az identity show --subscription <cloud_id> --resource-group <group> --name <identity> \
    --query principalId --output tsv
  az role assignment create --role AcrPull --scope <registry> \
    --assignee-object-id <the ID above> --assignee-principal-type ServicePrincipal
  ```

  `<group>` and `<identity>` are both the naming pattern with this use's `name` in it, such as
  `acme-orders-dev-api`. Very long names end with a hash.
- After a removal and a new start the identity is a new one, so the owner grants again.

These commands were not run, and no pull was tried live.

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
  import psycopg
  from azure.identity import DefaultAzureCredential

  credential = DefaultAzureCredential()  # finds the identity through AZURE_CLIENT_ID

  def connect():
      # For every new connection: a token runs out.
      token = credential.get_token("https://ossrdbms-aad.database.windows.net/.default").token
      return psycopg.connect(
          host=os.environ["DATABASE_HOST"], dbname=os.environ["DATABASE_NAME"],
          user=os.environ["DATABASE_USER"], password=token, sslmode="require")
  ```

- Try again if the first sign-in is refused: a new identity can take minutes to be known.
- Log its own database errors, without private data: a failed query's statement is not in the server's log. The
  first line of an error is, and can quote a bad value, so use bound parameters.
  [More](../../modules/postgres/README.md#the-servers-log).
- Make its own tables. The database is empty, and only the app can sign in to it. It is the server's
  [administrator](../../modules/postgres/README.md#the-app-is-the-administrator).

## Changing it later

| Setting | What a change does |
|---|---|
| `name` | **never change it.** It would mean new, empty resources, so the plan fails |
| `image`, `port`, `health_path`, `variables` | starts a new revision of the app. The old one serves until the new one is healthy |
| `registry` | starts a new revision of the app. The new registry needs the grant [first](#a-private-image) |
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
`url`, then the run fails at the database server: the account's policies refuse to delete it. The data is safe.
The platform team makes a last copy and exempts that one server, then the pipeline runs again.
[The whole order, and what to do after a mistake](../../modules/postgres/README.md#removing-it-on-purpose).

Not proven live. The tests use a simulated provider; each module's README lists what is known from
documentation or memory only.
