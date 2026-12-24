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
- **Storage** starts at 32 GiB and grows by itself. It never shrinks. Terraform ignores its size: going back
  to 32 GiB would replace the server.
- **Backups** allow going back to any moment of the last `backup_days`. They stay in the boundary's region,
  since a copy in the paired region may be outside `allowed_regions`. A lost region means a lost database.
- **After a failover** Terraform leaves the zones as they are.
- The server's name ends with 6 characters of a hash of the subscription ID, since it has to be unique in all
  of Azure.
- The server's administrator and its setting take no tags. Azure also makes a network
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

| | Stopped by |
|---|---|
| A change that would replace the server, such as another name | `prevent_destroy`: the plan fails, and nothing is touched |
| Taking the item out of the app spec | the policy of [`account`](../../solutions/account/README.md) that refuses to delete a Postgres server. **The run fails, and the data is safe** |

Terraform's own protection sits in the code of this module, so it goes when the module's call goes. The
policy then refuses the deletion with `RequestDisallowedByPolicy`.

**The policy looks at the server, not at a database in it.** That is why the module uses the database
`postgres`, which Azure makes with every server, and none of its own: Terraform deletes a database of its own
before it tries the server. An app that makes further databases does not add them to Terraform, so they are
safe too.

What the run deletes before it stops:

- the app and all that belongs to it, `url` included
- the database's private address, its administrator and the app's identity

The server, its data and the resource group stay. **Nobody can reach the server or sign in to it then.** Every
later run of the team's pipeline fails at the same place, until the item is back or the removal is finished.

**It was a mistake?** Put the item back and run the pipeline. It makes the rest anew. The app gets a new
address and a new identity of the same name. Whether PostgreSQL lets the new one use the old one's tables is
not proven live: the platform team may have to give them to it.

### Removing it on purpose

One order, for everyone:

1. **The team** takes the item out of the app spec and runs the pipeline. The run deletes the app and fails at
   the server. From now on nothing writes to the database.
2. **The platform team** makes a last copy, if the data is still needed. The server's own backups go with it.
   To get in, it makes itself an Entra administrator of the server, and a private endpoint in a group of its
   own. It takes the copy with `pg_dump`, tries it, and deletes that endpoint.
3. **The platform team** makes a policy exemption for this one server, as
   [`account`](../../solutions/account/README.md) describes. No other server is open to deletion then.
4. **The team** runs the pipeline again. It deletes the server and the group.
5. **The platform team** checks that the exemption is gone too.

If someone has deleted the server by hand, step 1 deletes the rest and does not fail. With the item still in
the app spec, a run would make a new, empty server of the same name. So stop the pipeline first, and ask the
platform team at once: Microsoft keeps the backups of a deleted server for five days and describes how to
restore it, without a guarantee.

Tried with the real provider against a stand-in for Azure that refuses to delete the server: the refused change
of name, the run that stops and what it deletes, a second such run, putting the item back, the run after the
refusal is lifted, and a server that was deleted by hand. The policy itself, the exemption and step 2 were not
tried.

## Not proven live

The tests use a simulated provider. The real provider, against the stand-in, applies this, then finds nothing
to change, also after the storage has grown and the zones were swapped. Known from documentation or memory
only:

- that Azure finds a new identity at once when it is made administrator. If not, run the pipeline again
- that the administrator may make tables in `postgres`. By Microsoft's documentation the schema `public` belongs
  to the administrators' role
- that Azure refuses a standby for `small`, and which regions have the sizes and zones
- the token's lifetime, and which root certificate the server's chain ends in
- that the account's policy refuses the deletion for the deploy identity, and an exemption lifts it
- that Azure lets a backup be restored after a deletion

It calls [`names`](../names/README.md) and [`private-endpoint`](../private-endpoint/README.md) by relative
path: when one changes, give this module a new version.
