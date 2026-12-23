# gcp/postgres

A PostgreSQL 17 database on Cloud SQL, with an address in the company's subnet and none outside it.

| Input | Meaning |
|---|---|
| `context` | as the factory passes it to an item. `network` must be set |
| `name` | the resource part of the names |
| `size` | `small` `db-custom-1-3840`, `medium` `db-custom-2-7680`, `large` `db-custom-4-15360` |
| `backup_days` | 7 to 35 |
| `high_availability` | a standby in another zone |
| `client` | `{email}`: the service account that signs in |
| `subnet_id` | the subnet that holds the address |
| `extensions` | extensions the app will create: `pg_trgm`, `vector`. This checks the names only. The app runs `CREATE EXTENSION` itself, since Terraform does not sign in to the database |

Outputs: `host` (the address; the port is 5432), `database` (`app`), `user`, and `built`, what the
database was made with, for the tests of a solution.

- **No public address.** Private Service Connect: an endpoint, which is an internal address and a
  forwarding rule, in the company's subnet. Only this project may make one. It makes no DNS zone.
- **TLS only.** A connection without it is refused.
- **No password.** `client` signs in by IAM, as `user`: its email without `.gserviceaccount.com`.
  Its `roles/cloudsql.instanceUser` covers the project, but it is a user on this instance only. The
  built-in `postgres` user has no password, so nobody can sign in as it.
- `user` has the role `cloudsqlsuperuser`. Without a role it could sign in and do nothing, and
  nobody could give it one from inside. It is Cloud SQL's highest role, not PostgreSQL's superuser.
- **Backups** are daily and stay in the boundary's region. `backup_days + 1` of them are kept.
  Going back to any moment works for the last 7 days only, whatever `backup_days` is: this edition
  keeps no more.
- The boundary's tags are set as labels here: the provider's default labels do not reach Cloud SQL.
- It enables the Cloud SQL, Compute Engine, Resource Manager and Service Directory APIs and leaves
  them on at destroy.

## How an app connects

Directly to `host`, over TLS, with an access token as the password. **Not** through a Cloud SQL
connector or the Auth Proxy: those need the instance's connection name, a DNS name and
`roles/cloudsql.client`, none of which the app gets.

1. Ask the metadata server for an access token of the app's own service account. Google's
   client libraries do this. Ask for the scope `https://www.googleapis.com/auth/sqlservice.login`
   alone if the library lets you, so that the token is good for nothing else.
2. Connect with the user `DATABASE_USER`, that token as the password and `sslmode=require` or
   stricter.
3. **Get a fresh token for every new connection.** One lasts about an hour. Connections that are
   already open stay open.

`sslmode=require` encrypts but does not check who answers. To check, use `verify-ca` with the
instance's CA certificate, which is not a secret:
`gcloud sql instances describe <instance> --format="value(serverCaCert.cert)"`. The certificate
does not name the address, so `verify-full` fails.

## Removing a database on purpose

Two protections are on, and no setting turns them off:

| Setting | Stops |
|---|---|
| `deletion_protection` | Terraform: a plan that removes or replaces the instance fails when applied |
| `settings.deletion_protection_enabled` | everyone, in the console, `gcloud` and the API |

So taking the item out of the app spec is not enough. **The pipeline then deletes the app and the
database's address, and stops at the database.** The data is safe, but the app is down: put the item
back and run the pipeline again, which makes both anew, perhaps with another address.

A team asks the platform team, and someone with the right to do so:

1. Turns off the second and deletes the instance:

   ```sh
   gcloud sql instances patch <instance> --project <project> --no-deletion-protection
   gcloud sql instances delete <instance> --project <project>
   ```
2. Has the team take the item out of the app spec, and runs the pipeline. It finds the instance gone
   and removes the rest. If the pipeline runs with the item still there, it makes a new, empty one.

A last backup is asked for and kept for 30 days. Check that it is there before you count on it. For
up to a week Google may refuse a new instance of the same name: use another `name`.

Terraform never drops the database or its user on their own (`deletion_policy = "PREVENT"`). It
would do so before it reaches the instance and its protection. So the module can't be given another
`client` either: the apply fails.

## Rights the endpoint needs

No `roles/compute.networkAdmin`. The deploy identity needs, by Google's documentation as search
results quote it:

- `roles/compute.loadBalancerAdmin` on the project, for the address and the forwarding rule
- `roles/compute.networkUser` on the subnet
- `servicedirectory.namespaces.create`, `servicedirectory.namespaces.delete`,
  `servicedirectory.services.create` and `servicedirectory.services.delete` on the project. Google
  lists each endpoint in Service Directory, as the caller, and makes the namespace
  `goog-psc-default` for the first in a region. `gcp/boundary` has to grant these four; without them
  the apply stops at the forwarding rule

## Not proven live

The tests use a simulated provider. A plan with the real one accepts the settings, and against a
stand-in for Google's API it creates the endpoint and changes its labels. Known from documentation,
secondary sources or memory only:

- **That use of the subnet is enough to make the endpoint.** Google also lists `compute.networks.use`
  on the network's host project. The deploy identity does not get it: `networkUser` on the subnet
  probably covers it. Check this first in a live project. If it does not, the apply stops at the
  forwarding rule, with an error that names the permission.
- The four Service Directory rights above.
- That once the instance is deleted by hand, Terraform sees that its database and user are gone too.
- That Cloud SQL accepts an endpoint made by this project in another project's network when only
  this project is on its list.
- Signing in with a token over a direct connection, the token's scope, and what the certificate names.
- That Cloud SQL gives an IAM user `cloudsqlsuperuser` when it is made.
- That `vector` and `pg_trgm` need no database flag.
- That deleting the instance makes the last backup, and where that is stored.
- APIs, service accounts and grants take a while to work everywhere. A first apply can fail and
  succeed on a second, and an app's first sign-in can be refused for some minutes.

It calls `gcp/names` by relative path. `item.yaml` cannot list it under `uses`, because a module may
only use lower tiers: when `gcp/names` changes, give this module a new version too.
