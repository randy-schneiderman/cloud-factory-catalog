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

Outputs: `host` (the server's own name; the port is 5432) and `database` (`postgres`, the one Azure makes with
the server).

- **No public access.** The only way in is a [private endpoint](../private-endpoint/README.md). Until its
  address is in DNS, `host` leads nowhere.
- **TLS only.** The server's setting `require_secure_transport` is kept on.
- **The log leaves out private data as far as it can.** [More](#the-servers-log).
- **Storage** starts at 32 GiB and grows by itself. It never shrinks. Terraform ignores its size: going back
  to 32 GiB would replace the server.
- **Backups** allow going back to any moment of the last `backup_days`. They stay in the boundary's region,
  since a copy in the paired region may be outside `allowed_regions`. A lost region means a lost database.
- **After a failover** Terraform leaves the zones as they are.
- The server's name ends with 6 characters of a hash of the subscription ID, since it has to be unique in all
  of Azure.
- The server's administrator and its setting take no tags. Azure also makes a network
  interface for the endpoint, without tags.

## The server's log

By itself PostgreSQL logs the text of a statement that fails, and details that can quote a row. The module
turns both off: `log_min_error_statement` is `panic` and `log_error_verbosity` is `terse`.

- **A failed query's statement is not in the log.** The driver returns the whole error to the app, which has to
  log what is needed to find the fault, without private data.
- **The first line of an error is still logged, and can quote a bad value**, as in `invalid input syntax for type
  integer: "..."`. Use bound parameters, so that values are not part of the statement.
- The app is the administrator, and may be able to change these two for its own sessions. It should not.

**Who can read it:** nobody through the database's address. By Microsoft's documentation, every role that can
read the server in Azure may download its log files, `Reader` included. Azure keeps such files only when the
server's setting for it is on, which the module does not do. A diagnostic setting for `PostgreSQLLogs` sends the
log to where it says: then whoever can read that place reads it. The deploy identity may not make one.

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
   `sslmode=verify-full`, which checks the server's certificate and name. The client needs the roots
   `DigiCert Global Root G2` and `Microsoft RSA Root Certificate Authority 2017` (by Microsoft's documentation).
3. **Ask the library for the token before every new connection.** A token runs out, after some hours at most.
   Connections that are already open stay open. A pool needs a hook for this, not a fixed password.

## What protects it from deletion

| | Stopped by |
|---|---|
| A change that would replace the server, such as another name | `prevent_destroy`: the plan fails, and nothing is touched |
| Taking the item out of the app spec | [the policies of `account`](../../solutions/account/README.md#deleting-what-holds-data). **The run fails, and the data is safe** |

Terraform's own protection sits in the code of this module, so it goes when the module's call goes. The
account's policies then refuse the deletion.

**The module has no database of its own.** It uses `postgres`, which Azure makes with every server. Terraform
would try to delete a database of its own before the server, and then the data would hang on the policy for
databases alone. The app's further databases are not in Terraform either.

What the run deletes before it stops:

- the app and all that belongs to it, `url` included
- the database's private address, its administrator and the identity's other grants. The server's settings go
  back to Azure's defaults

The server, its data, the resource group and **the app's identity** stay: the server depends on `admin`, so
Terraform deletes it before the identity, and goes no further when that is refused. **Nobody can reach the server or sign in to it then.** Every
later run of the team's pipeline fails at the same place, until the item is back or the removal is finished.

**It was a mistake?** Put the item back and run the pipeline. It makes the rest anew. The app gets a new
address and signs in as the same identity, so it finds its tables as before: PostgreSQL ties its users to the
identity's object ID. That the data is usable again after the administrator was removed and added is not proven
live.

### Removing it on purpose

One order, for everyone:

1. **The team** takes the item out of the app spec and runs the pipeline. The run deletes the app and fails at
   the server. From now on nothing writes to the database.
2. **The platform team** makes a last copy, if the data is still needed. The server's own backups go with it.
   To get in, it makes itself an Entra administrator of the server, and a private endpoint in a group of its
   own. It takes the copy with `pg_dump`, tries it, and deletes that endpoint.
3. **The platform team** gives this one server its two exemptions, as
   [`account`](../../solutions/account/README.md#deleting-what-holds-data) describes, and waits until they work.
   Always before the next step.
4. **The team** runs the pipeline again, with the item still out of the app spec. It deletes the server and the
   group.
5. **The platform team** deletes the exemptions, if they did not go with the server.

If someone has deleted the server by hand, step 1 deletes the rest and does not fail. With the item still in
the app spec, a run would make a new, empty server of the same name. So stop the pipeline first, and ask the
platform team at once: Microsoft keeps the backups of a deleted server for five days and describes how to
restore it, without a guarantee.

Tried with the real provider against a stand-in for Azure that refuses to delete the server: the refused change
of name, the run that stops and what it deletes (the identity is kept), a second such run, putting the item back, the run after the
refusal is lifted, and a server that was deleted by hand. The policies themselves, the exemptions and step 2
were not tried.

## Not proven live

The tests use a simulated provider. The real provider, against the stand-in, applies this, then finds nothing
to change, also after the storage has grown and the zones were swapped. Known from documentation or memory
only:

- that Azure finds a new identity at once when it is made administrator. If not, run the pipeline again
- that the administrator may make tables in `postgres`. By Microsoft's documentation the schema `public` belongs
  to the administrators' role
- that Azure refuses a standby for `small`, and which regions have the sizes and zones
- the token's lifetime, and which root certificates the server's chain ends in
- that the account's policies refuse the deletion, and exemptions lift it
- that Azure accepts the two log settings. Its documentation lists both, with these values, as changeable
  without a restart
- that Azure lets a backup be restored after a deletion

It calls [`names`](../names/README.md) and [`private-endpoint`](../private-endpoint/README.md) by relative
path: when one changes, give this module a new version.
