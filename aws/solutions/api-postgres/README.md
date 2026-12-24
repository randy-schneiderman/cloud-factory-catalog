# api-postgres

Your container behind an internal load balancer, with a private PostgreSQL database. It is made of
`container-service` and `postgres`; their READMEs list what they create and their limits.

**Traffic to the load balancer is unencrypted HTTP until you set `certificate_arn` and `hostname`.** It stays inside the
private network, but anyone who can read traffic there can read it.

| Setting | Meaning | Default |
|---|---|---|
| `image` | container image, for x86-64, with its registry and tag or digest | required |
| `name` | keeps two uses in one boundary apart. [Never change it](#changing-it-later) | `api` |
| `port` | port your app listens on | `8080` |
| `health_path` | path that answers when your app is healthy | `/health` |
| `variables` | your app's environment variables. Never a secret | `{}` |
| `size` | `small`, `medium` or `large`, for the container and the database | `small` |
| `backup_days` | days that database backups are kept, 7 to 35 | `7` |
| `high_availability` | a standby database in another zone | `false` |
| `certificate_arn` | aws only: ACM certificate, of this account and region, for HTTPS. Needs `hostname` | none: HTTP |
| `hostname` | aws only: DNS name the certificate covers. Needs `certificate_arn` | none |
| `client_cidrs` | aws only: private IPv4 ranges that may call the API, beside the network's own subnets | `[]` |

| Output | Meaning |
|---|---|
| `url` | `https://<hostname>` with a certificate, else `http://` and the load balancer's own name |
| `database_host`, `database_name` | where the database is |
| `service_identity` | ARN of the role your app runs as |

## What your app receives

| Variable | Value |
|---|---|
| `DATABASE_HOST`, `DATABASE_NAME`, `DATABASE_USER` | how to connect, on port 5432 with TLS |
| `DATABASE_AUTH` | `secret` |
| `DATABASE_SECRET` | ARN of the secret with the password, never the password itself |

Your app reads the secret with an AWS SDK, as the role it runs as. The secret is JSON with `username`
and `password`. **The password changes every 7 days**: read the secret again when signing in fails.

The app signs in as the database's master user and may do everything in it. Version 0.1.0 offers no
further user with fewer rights.

`variables` cannot set these names, nor `DOCUMENTS_STORAGE`, `MODEL` or `SEARCH_ENDPOINT`.

The text of a failed query is not in the database's log. Your driver returns the error to the app. The
first line of an error can still quote a bad value, so use bound parameters. Who can read that log is in
the [`postgres` README](../../modules/postgres/README.md#the-databases-log).

## Before you use it

- The network must have private subnets in two zones, with a way to your image registry, Secrets Manager
  and CloudWatch Logs.
- `health_path` must answer without sign-in within about 2 minutes of the start, also while the database
  is briefly away. The run fails if your app does not become healthy.
- Everything in the network's subnets can call the API, so your app needs a sign-in of its own.
- Give every release its own image tag or digest. A new image under the same tag is not deployed.
- The image must be public or in ECR. Other registries that need a login do not work.
- An image in ECR in another account needs that repository's own policy to let this account in.
- The database is protected from deletion. [Ask the platform team first](#removing-it).
- Callers outside the network's subnets, such as over a VPN, need their range in `client_cidrs`.
- For HTTPS, your network or DNS team points `hostname` at the load balancer. An app spec cannot do that,
  and `url` does not work before. The `container-service` README says where to read the load balancer's
  name.

## Changing it later

**Never change `name`.** The run would stop halfway: the API is removed, and then AWS refuses to take
the database's subnet group from under it. For another name, add a second use, move the data, then
remove the first.

| Change | What happens |
|---|---|
| `image`, `variables`, `health_path` | a new container starts beside the old one, which stops once the new one is healthy |
| `port` | the same, but the API is unreachable until the new container is healthy |
| `size` | a new container, as above. The database changes in its next maintenance window and restarts, which takes minutes. Until then every plan shows the change again |
| `high_availability` | the database gains or loses its standby in the next maintenance window. It is not replaced, and keeps its data |
| `backup_days` | nothing restarts |
| `certificate_arn` and `hostname`, added or removed | the app does not restart. A new listener is made, then the open port changes between 80 and 443, then the old listener goes. The old `url` stops there and the new one starts, so callers have a short break until they change to it |
| another `certificate_arn` | swapped in place |
| another `hostname` | only `url` changes. Have the DNS record made first |
| `client_cidrs` | takes effect at once |

What AWS does here comes from its documentation, partly from memory.

## Removing it

Ask the platform team **before** you take the item out of the app spec: they first switch off the
database's protection. Without that, the run deletes the API and its load balancer and then stops at the
database. The data is safe but the API is down, and putting the item back makes a new load balancer with
another name, which your DNS record and callers must follow. The steps are in the `postgres` README,
[Removing it](../../modules/postgres/README.md#removing-it).

**Not proven live**, like the modules it uses.
