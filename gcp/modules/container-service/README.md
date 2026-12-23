# gcp/container-service

One container on Cloud Run, for the company network only.

| Input | Meaning |
|---|---|
| `context` | as the factory passes it to an item |
| `name` | the resource part of the service name |
| `image`, `port`, `health_path` | the container, the port it listens on, and the path that answers when it is healthy |
| `size` | `small` 1 vCPU and 1 GiB, `medium` 1 vCPU and 2 GiB, `large` 2 vCPU and 4 GiB |
| `variables` | environment variables. Never a secret. Default none |
| `service_account` | email of the account the app runs as. The project's default accounts are refused |
| `subnet_id` | the subnet all of its traffic leaves through |

Output `url`.

- **Ingress is internal**, whatever the `public_ip` guardrail says.
- **Callers must sign in** with a Google identity that has `roles/run.invoker` on the service. This
  module grants it to nobody.
- All outgoing traffic goes through the subnet, also to the internet and to Google's APIs. What it
  can reach is up to the company's network. For Google's APIs the subnet needs Private Google Access.
- The app has four minutes to start. After that, three failed health checks in a row, 30 seconds
  apart, restart it. So `health_path` should not fail just because a database is away.
- Cloud Run sets `PORT`, from `port`, and `K_SERVICE`, `K_REVISION` and `K_CONFIGURATION`. They are
  refused in `variables`.
- With no requests it runs no instance, and the first request waits for one to start. The CPU is
  paid for, and runs at full speed, only during a request.
- The service name follows the naming pattern, cut to 49 characters by `gcp/names`.
- It enables the Compute Engine and Cloud Run APIs and leaves them on at destroy.

## Deletion protection

`deletion_protection` is on: Terraform refuses to delete or replace the service.

**If the very first start fails**, because the image is wrong or the app does not listen on `port`,
the pipeline can't repair it. Cloud Run has made the service, Terraform wants to replace it, and the
protection refuses: `cannot destroy service without setting deletion_protection=false`. Someone with
the right to do so deletes the failed service, which holds no data, and the pipeline runs again:

```sh
gcloud run services delete <service> --project <project> --region <region>
```

A later release that fails to start does not have this problem: the old one keeps running, and the
next apply updates the service.

## Not proven live

The tests use a simulated provider. Known from documentation, secondary sources or memory only:

- That Cloud Run counts requests from the Shared VPC network as internal. Google documents it for a
  service that sends its own traffic to that network, as this one does.
- That the service agent's grants from `account` are enough for the subnet.
- The longest name and the four minutes.

The failed first start was tried with the real provider against a stand-in for Google's API.

It calls `gcp/names` by relative path. `item.yaml` cannot list it under `uses`, because a module may
only use lower tiers: when `gcp/names` changes, give this module a new version too.
