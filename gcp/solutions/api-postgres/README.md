# gcp/api-postgres

An API in a container on Cloud Run, with its own PostgreSQL database on Cloud SQL. Both are on the
company network only.

| Setting | Meaning | Default |
|---|---|---|
| `image` | your app's container image | required |
| `name` | keeps two uses in one boundary apart | `api` |
| `port` | the port your app listens on | 8080 |
| `health_path` | answers when your app is healthy | `/health` |
| `variables` | environment variables. Never a secret | `{}` |
| `size` | `small`, `medium` or `large`, for the app and the database | `small` |
| `backup_days` | how long backups are kept, 7 to 35 | 7 |
| `high_availability` | a standby database in another zone | `false` |
| `subnet` | gcp only: name of the subnet to use | the first in the boundary's region |
| `callers` | gcp only: who may call the API | `[]`: nobody but the deploy identity |

| Output | Meaning |
|---|---|
| `url` | the API's address |
| `database_host`, `database_name` | the database |
| `service_identity` | email of the service account the app runs as |

Built from [`container-service`](../../modules/container-service/README.md),
[`postgres`](../../modules/postgres/README.md) and
[`workload-identity`](../../modules/workload-identity/README.md). Their READMEs have the details.

## What your app must do

- Listen on `port`, and answer `health_path` within four minutes of starting. Do not let that path
  fail because the database is away, or the app is restarted for it.
- Connect to the database with these variables, which `variables` may not hold:

  | Variable | Value |
  |---|---|
  | `DATABASE_HOST` | the database's address. The port is 5432 |
  | `DATABASE_NAME` | `app` |
  | `DATABASE_USER` | the service account, without `.gserviceaccount.com` |
  | `DATABASE_AUTH` | `iam` |

- **Sign in with an access token, not a password.** Get one for the app's own service account from
  Google's client library, use it as the password, and get a fresh one for every new connection.
  Use TLS with `sslmode=verify-ca` and the database's CA certificate, so that the token goes to this
  database only. `sslmode=require` is the fallback: it does not check who answers. Do not use a
  Cloud SQL connector.
  [How an app connects](../../modules/postgres/README.md#how-an-app-connects) has the steps.
- Try again if the first sign-in is refused: a new right can take minutes to work.
- Make its own tables. The database is empty, and only the app can sign in to it. The app has Cloud
  SQL's highest role there, and can probably make users with a password: don't.
- Handle database errors itself. The database's log, which everyone who may read the project can read,
  holds neither the failed statement nor the details; the driver gives the app both. The message can still
  quote a bad value, and a syntax error a piece of the statement, so send values as bound parameters,
  never written into the SQL.
  [Finding errors](../../modules/postgres/README.md#finding-errors) says more.
- Come as an image for `linux/amd64`, in Artifact Registry or public on Docker Hub. For a repository in
  another project, its owner grants Cloud Run's service agent `roles/artifactregistry.reader` there.
  Give every release its own tag or digest: a new image under the same tag deploys nothing.
- Leave `PORT`, `K_SERVICE`, `K_REVISION` and `K_CONFIGURATION` out of `variables`: Cloud Run sets
  them, and the plan refuses them.

## Who can call it

Callers must be on the company network **and** sign in with a Google identity that has
`roles/run.invoker` on the service. Each request carries an ID token made for `url`.

**By default nobody but the deploy identity can call it yet.** To let someone in, add them to
`callers` in the app spec and run the pipeline:

```yaml
callers:
  - serviceAccount:web@acme-shop-dev.iam.gserviceaccount.com
  - group:orders@acme.example
```

Each is `serviceAccount:`, `group:` or `user:` and an email, in lower case. They get
`roles/run.invoker` on this one service. `allUsers`, `allAuthenticatedUsers`, `domain:` and anything
else are refused.

The database's port, 5432, is open to everyone the company's network lets through to the subnet. TLS
and the IAM sign-in keep others out.

The network must also lead to `url`: its `run.app` name has to resolve to a private way to Google's
APIs, which the network team sets up.

## Who can see what

**The people the factory gives read access can read the project's logs, but not the data.**
That includes the app's log and the database's. They see the service and its variables too, so no
secret goes there. The project's owners, and whoever of the platform team holds a role over the data,
can reach the database.

## Before you use it

- The network needs a subnet in the boundary's region, with free addresses for the app's instances
  and one for the database.
- The deploy identity needs some rights for the database's address. See
  [Rights the endpoint needs](../../modules/postgres/README.md#rights-the-endpoint-needs).

## Changing it later

- **Never change `name`.** It does not rename anything, and makes no new database either: the pipeline
  deletes the app and stops at the old database, whose data is safe. The app is down until the old
  `name` is back and the pipeline has run again.
- `size` restarts the database, so it is away for some minutes. Changing `high_availability` may
  interrupt it too. Pick a quiet time.
- `subnet` moves the app and gives the database another address: the app is without it until both are
  done.
- `backup_days`, `callers`, `variables`, `port`, `health_path` and `image` leave the database running.
- The region comes from the boundary and the PostgreSQL version from this item. No setting changes
  either.

## Removing it

Ask the platform team first: the database is protected, and they have to delete it by hand. Then the
item comes out of the app spec before anything else is done. That run deletes the app and stops at
the database, with the data safe. The rest, and why the order matters, is in
[Removing a database on purpose](../../modules/postgres/README.md#removing-a-database-on-purpose).

## Not proven live

The tests use a simulated provider; each module's README lists what is known from documentation or
memory only. The [checklist](../../README.md#what-a-live-test-must-prove) puts it in order.
