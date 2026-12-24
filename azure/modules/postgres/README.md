# postgres

A PostgreSQL 17 database on Azure Database for PostgreSQL flexible server, with a private address in the
company's subnet and no public access.

| Input | Meaning |
|---|---|
| `context`, `resource_group` | where it is made |
| `name` | the resource part of the server's name |
| `size` | `small` `B_Standard_B2s`, `medium` `GP_Standard_D2ds_v5`, `large` `GP_Standard_D4ds_v5` |
| `backup_days` | 7 to 35 |
| `high_availability` | a standby in another zone. Needs `medium` or `large`, and a region with zones |
| `admin` | `{name, principal_id}` of the managed identity that signs in. `name` becomes the database user, so at most 63 characters |
| `subnet_id` | the subnet that holds the address. Not a delegated one |
| `private_dns_zones` | the company's zones by name, as resource IDs. `privatelink.postgres.database.azure.com` is the one used. Default `{}`: the company registers the address itself |

Outputs: `host` (the server's own name; the port is 5432) and `database` (`app`).

- **No public access.** The only way in is a [private endpoint](../private-endpoint/README.md). Until its
  address is in DNS, `host` leads nowhere.
- **TLS only.** The server's setting `require_secure_transport` is kept on.
- **Storage** starts at 32 GiB and grows by itself. It never shrinks. Terraform ignores its size: going back
  to 32 GiB would replace the server.
- **Backups** allow going back to any moment of the last `backup_days`. They stay in the boundary's region,
  since a copy in the paired region may be outside `allowed_regions`. A lost region means a lost database.
- **After a failover** Terraform leaves the zones as they are.
- The server's name ends with 6 characters of a hash of the subscription ID, since it has to be unique in all
  of Azure.
- The database, its administrator and the server's setting take no tags. Azure also makes a network
  interface for the endpoint, without tags.

## The app is the administrator

There is no password, and password sign-in is off. The one identity in `admin` is the server's Entra
administrator, so:

- it can make tables, schemas, roles and further databases, and drop them. Whoever takes over the app has the
  whole server. Use one server per app, as this module does
- the app that serves requests and the one that changes tables have the same rights. To separate them, the
  app can make a role with fewer rights and use `SET ROLE`
- **nobody else can sign in**, people included. In an emergency the platform team adds an Entra administrator
  to the server. Terraform leaves one added by hand in place, so remove it afterwards
- it is not PostgreSQL's superuser, and cannot change the server's settings, backups or network

## How an app connects

With the access token of its managed identity as the password:

1. Get a token for the scope `https://ossrdbms-aad.database.windows.net/.default`. Azure's client libraries do
   it, as in `DefaultAzureCredential`, once they know the identity's client ID.
2. Connect to `host`, port 5432, with the identity's name as the user, the token as the password, and
   `sslmode=verify-full` with the system's root certificates, or at least `sslmode=require`.
3. **Ask the library for the token before every new connection.** A token runs out, after some hours at most.
   Connections that are already open stay open. A pool needs a hook for this, not a fixed password.

## What protects it from deletion

| | Stopped? |
|---|---|
| A change that would replace the server, such as another name | yes: the plan fails (`prevent_destroy`) |
| **Taking the item out of the app spec** | **no. The pipeline deletes the server and its data** |
| Deleting it with the deploy identity in another way | no |

Terraform's protection sits in the code of this module, so it goes when the module's call goes. Azure's own
protection is a delete lock, and the deploy identity may not make one, since locks also guard the factory's
own things. **So the platform team puts one on each database that matters**, after the first run:

```sh
az lock create --name keep-database --lock-type CanNotDelete --subscription <cloud_id> \
  --resource-group <group> --resource-type Microsoft.DBforPostgreSQL/flexibleServers --resource <server>
```

With the lock, taking the item out deletes the app and the database's address and then stops with
`ScopeLocked`. The data and the app's identity stay. Put the item back and run the pipeline: it makes the rest
anew, and the app gets a new address.

If a server is deleted all the same, Microsoft keeps its backups for five days and describes how to restore
it, without a guarantee. Stop the pipeline first, since a run would make a new, empty server of the same name,
and ask the platform team at once.

### Removing it on purpose

1. If there is a lock, the platform team removes it:

   ```sh
   az lock delete --name keep-database --subscription <cloud_id> \
     --resource-group <group> --resource-type Microsoft.DBforPostgreSQL/flexibleServers --resource <server>
   ```
2. The team takes the item out of the app spec and runs the pipeline. That also works after a run that the
   lock stopped, and after someone deleted the server by hand.

Tried with the real provider against a stand-in for Azure: the refused change of name, the run that the lock
stops, putting the item back, and removal with the lock gone or the server gone. The `az` commands were not
run.

## Not proven live

The tests use a simulated provider. The real provider, against the stand-in, applies this, then finds nothing
to change, also after the storage has grown and the zones were swapped. Known from documentation or memory
only:

- that Azure finds a new identity at once when it is made administrator. If not, run the pipeline again
- that the administrator may make tables in `app`. By Microsoft's documentation the schema `public` belongs
  to the administrators' role
- that Azure refuses a standby for `small`, and which regions have the sizes and zones
- the token's lifetime, and which root certificate the server's chain ends in
- that a lock on the server also covers its databases, and that Azure lets a backup be restored after a
  deletion

It calls [`names`](../names/README.md) and [`private-endpoint`](../private-endpoint/README.md) by relative
path: when one changes, give this module a new version.
