# api-postgres

Your container behind an internal load balancer, with a private PostgreSQL database. It is made of
`container-service` and `postgres`; their READMEs list what they create and their limits.

**Traffic to the load balancer is unencrypted HTTP until you set `certificate_arn`.** It stays inside the
private network, but anyone who can read traffic there can read it.

| Setting | Meaning | Default |
|---|---|---|
| `image` | container image, for x86-64, with its registry and tag or digest | required |
| `name` | keeps two uses in one boundary apart | `api` |
| `port` | port your app listens on | `8080` |
| `health_path` | path that answers when your app is healthy | `/health` |
| `variables` | your app's environment variables. Never a secret | `{}` |
| `size` | `small`, `medium` or `large`, for the container and the database | `small` |
| `backup_days` | days that database backups are kept, 7 to 35 | `7` |
| `high_availability` | a standby database in another zone | `false` |
| `certificate_arn` | aws only: ACM certificate, of this account and region, for HTTPS | none: HTTP |

| Output | Meaning |
|---|---|
| `url` | address of the API, reachable from the subnets of the network only. `https` with a certificate, `http` without |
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

`variables` cannot set these names, nor `DOCUMENTS_STORAGE`, `MODEL` or `SEARCH_ENDPOINT`.

## Before you use it

- The network must have private subnets in two zones, with a way to your image registry, Secrets Manager
  and CloudWatch Logs.
- `health_path` must answer without sign-in, also while the database is briefly away. The run fails if
  your app does not become healthy.
- An image in ECR in another account needs that repository's own policy to let this account in.
- The database is protected from deletion. The `postgres` README says how to remove it.

- With a certificate, give the load balancer a DNS name from it: `url` holds AWS's own name, which the
  certificate does not cover.

**Not proven live**, like the modules it uses.
