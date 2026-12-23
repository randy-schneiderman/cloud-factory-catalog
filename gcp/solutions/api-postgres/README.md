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
  Google's client library, use it as the password, over TLS (`sslmode=require` or stricter), and
  get a fresh one for every new connection. Do not use a Cloud SQL connector.
  [How an app connects](../../modules/postgres/README.md#how-an-app-connects) has the steps.
- Try again if the first sign-in is refused: a new right can take minutes to work.
- Make its own tables. The database is empty, and only the app can sign in to it.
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

The network must also lead to `url`: its `run.app` name has to resolve to a private way to Google's
APIs, which the network team sets up.

## Before you use it

- The network needs a subnet in the boundary's region, with free addresses for the app's instances
  and one for the database.
- The deploy identity needs some rights for the database's address. See
  [Rights the endpoint needs](../../modules/postgres/README.md#rights-the-endpoint-needs).

## Removing it

The database is protected, so taking the item out of the app spec does not finish: the pipeline
deletes the app and the database's address, and stops at the database, with the data safe. Ask the
platform team first. They delete the database, as described
[there](../../modules/postgres/README.md#removing-a-database-on-purpose); then take the item out.

Not proven live. The tests use a simulated provider; each module's README lists what is known from
documentation or memory only.
