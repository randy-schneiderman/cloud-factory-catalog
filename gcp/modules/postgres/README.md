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

Outputs: `host` (the address; the port is 5432), `database` (`app`) and `user`.

- **No public address.** Private Service Connect: an endpoint, which is an internal address and a
  forwarding rule, in the company's subnet. Only this project may make one. It makes no DNS zone.
- **TLS only.** A connection without it is refused.
- **No password.** `client` signs in by IAM, as `user`: its email without `.gserviceaccount.com`.
  Its `roles/cloudsql.instanceUser` covers the project, but it is a user on this instance only. The
  built-in `postgres` user has no password, so nobody can sign in as it.
  The role has no condition that names the instance: Google documents one for connecting through
  Cloud SQL's proxy, but not for signing in, and if it did not hold there nobody could sign in.
- `user` has the role `cloudsqlsuperuser`. Without a role it could sign in and do nothing, and
  nobody could give it one from inside. It is Cloud SQL's highest role, not PostgreSQL's superuser.
  **The app can probably make more users with it, ones with a password too**, and nothing here stops
  that. Whoever knows such a password signs in without IAM.
- **Backups** are daily and stay in the boundary's region. `backup_days + 1` of them are kept.
  Going back to any moment works for the last 7 days only, whatever `backup_days` is: this edition
  keeps no more.
- **The database's log holds no failed statement and no error detail**, since everyone who may read the
  project reads it. See [Finding errors](#finding-errors).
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
2. Connect with the user `DATABASE_USER`, that token as the password, and `sslmode=verify-ca` with
   the instance's CA certificate. The app then sends its token only to this database. The
   certificate is not a secret, and the app can get it through `variables`, under a name of your own:

   ```sh
   gcloud sql instances describe <instance> --project <project> --format="value(serverCaCert.cert)"
   ```

   When Google renews that CA, replace it. `verify-full` fails, because the certificate does not
   name the address. As a fallback, `sslmode=require` encrypts, but does not check who answers.
3. **Get a fresh token for every new connection.** One lasts about an hour. Connections that are
   already open stay open.

**Who can reach port 5432:** everyone whose traffic the company's network lets through to the
subnet. No firewall rule is made here. TLS and the IAM sign-in are what keeps others out.

## Finding errors

PostgreSQL would log a failed statement with its text, and details that can quote a row. Two flags stop
that: `log_min_error_statement` = `panic` and `log_error_verbosity` = `terse`.

- **What you lose:** the log shows that an error happened and its message, such as `duplicate key value
  violates unique constraint "orders_pkey"`, but not which statement failed, nor the detail, hint or
  context.
- **Where to look instead:** the database still sends all of it to the app, through its driver. Handle
  the error there. If the app logs it, leave out the statement, the detail and any value: the same
  people read the app's log.
- **The message itself can still quote a value**, as in `invalid input syntax for type integer: "..."`.
  A syntax error quotes a piece of the statement. So send values as bound parameters, apart from the
  SQL, and never write them into it. Check them in the app first.

Security scanners may report both flags, since they prefer fuller logs.

## Removing a database on purpose

Two protections are on, and no setting turns them off:

| Setting | Stops |
|---|---|
| `deletion_protection` | Terraform: a plan that removes or replaces the instance fails when applied |
| `settings.deletion_protection_enabled` | everyone, in the console, `gcloud` and the API |

So taking the item out of the app spec is not enough. **The pipeline then deletes the app and the
database's address, and stops at the database.** The data is safe, but the app is down: put the item
back and run the pipeline again, which makes both anew, perhaps with another address.

To remove it for good, a team asks the platform team first. **Keep this order**: once the instance is
gone, Terraform can't look up the database and user it still has in its state, and every plan of the
app fails with error 404. "Platform" is someone with the right to do these steps.

1. **Team:** take the item out of the app spec and run the pipeline. It deletes the app and **fails,
   as it should,** at the database and its user: `cannot destroy SQLDatabase`.
2. **Platform:** make a backup and check that it succeeded. It comes after the app is gone, so that
   nothing is written after it.

   ```sh
   gcloud sql backups create --instance <instance> --project <project>
   gcloud sql backups list --instance <instance> --project <project>
   ```
3. **Platform:** delete the database, then its user. While the app was running, Google would probably
   refuse, because the database was in use.

   ```sh
   gcloud sql databases delete app --instance <instance> --project <project>
   gcloud sql users delete <DATABASE_USER> --instance <instance> --project <project>
   ```
4. **Team:** run the pipeline again. It **fails, as it should,** at the instance:
   `deletion_protection is set to true`. The database and its user are now out of the state.
5. **Platform:** turn off the protection and delete the instance.

   ```sh
   gcloud sql instances patch <instance> --project <project> --no-deletion-protection
   gcloud sql instances delete <instance> --project <project>
   ```
6. **Team:** run the pipeline once more. It finishes without an error.

The backup of step 2 is the one that counts. It stays until someone deletes it
(`retain_backups_on_delete`), and the daily ones stay for their usual time. Google also makes a last
backup when the instance is deleted, kept for 30 days, but by then the instance is empty. For up to
a week Google may refuse a new instance of the same name: use another `name`.

**If the instance is already gone** and the plans fail with 404, someone who may change the app's
state takes the two out of it, `<use>` being the item's name in the app spec, and runs the pipeline:

```sh
terraform state rm \
  module.<use>.module.postgres.google_sql_database.this \
  module.<use>.module.postgres.google_sql_user.this
```

Terraform never deletes the database or its user on their own (`deletion_policy = "PREVENT"`). It
would do so before it reaches the instance and its protection. So the module can't be given another
`client` either: the apply fails.

## If the first creation fails

Terraform then forgets the instance, so the next run makes it again. If Google kept the failed one,
that run stops because the name is taken. Someone with the right to do so deletes it with the two
commands of step 5 above, and picks another `name` if Google still holds this one.

## Rights the endpoint needs

No `roles/compute.networkAdmin`. The deploy identity needs, by Google's documentation as search
results quote it:

- `roles/compute.loadBalancerAdmin` on the project, for the address and the forwarding rule
- `roles/compute.networkUser` on the subnet
- `servicedirectory.namespaces.create`, `servicedirectory.namespaces.delete`,
  `servicedirectory.services.create` and `servicedirectory.services.delete` on the project. Google
  lists each endpoint in Service Directory, as the caller, and makes the namespace
  `goog-psc-default` for the first in a region. `gcp/boundary` grants these four, in the role
  `factoryEndpointUser`

## Not proven live

The tests use a simulated provider. A plan with the real one accepts the settings, and against a
stand-in for Google's API it creates the endpoint and changes its labels. Known from documentation,
secondary sources or memory only:

- **That use of the subnet is enough to make the endpoint.** Google also lists `compute.networks.use`
  on the network's host project. The deploy identity does not get it: `networkUser` on the subnet
  probably covers it. Check this first in a live project. If it does not, the apply stops at the
  forwarding rule, with an error that names the permission.
- The four Service Directory rights above.
- The removal in the order above. It was tried with the real provider against a stand-in for Google's
  API, up to a clean last run, and so were putting the item back halfway and the way out with
  `state rm`. The `gcloud` commands themselves were not run, only the calls they should make.
- That a backup made by hand outlives the instance, and that Google refuses to delete a database in
  use.
- Whether a condition on `roles/cloudsql.instanceUser` that names the instance holds for signing in.
  If it does, add one.
- That Cloud SQL accepts an endpoint made by this project in another project's network when only
  this project is on its list.
- Signing in with a token over a direct connection, the token's scope, and what the certificate names.
- That Cloud SQL gives an IAM user `cloudsqlsuperuser` when it is made.
- That `vector` and `pg_trgm` need no database flag.
- That the two log flags keep statements and details out of the log. Google's list of flags has both,
  with these values and without a restart, as search results quote it. Another Google page leaves
  `panic` out of the values.
- That deleting the instance makes the last backup, and where that is stored.
- What `cloudsqlsuperuser` can do, such as making users with a password.
- APIs, service accounts and grants take a while to work everywhere. A first apply can fail and
  succeed on a second, and an app's first sign-in can be refused for some minutes.

It calls `gcp/names` by relative path. `item.yaml` cannot list it under `uses`, because a module may
only use lower tiers: when `gcp/names` changes, give this module a new version too.
