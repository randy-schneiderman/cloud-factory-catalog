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
| `callers` | who may call it: `serviceAccount:`, `group:` or `user:` and an email, in lower case. `allUsers`, `allAuthenticatedUsers`, `domain:` and all else are refused. Default none |

Output: `url`.

- **Ingress is internal**, whatever the `public_ip` guardrail says.
- **Callers must sign in** with a Google identity. Those in `callers` get `roles/run.invoker` on this
  one service. With the default nobody but the deploy identity, which manages every service of the
  project, can call it.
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

None. The service holds no data, and with protection on, one whose very first start failed could
not be repaired through the pipeline: Terraform wants to replace it, and the protection refuses. So
a change of `name` replaces the service, and taking it out of the app spec deletes it.

## Not proven live

The tests use a simulated provider. Known from documentation, secondary sources or memory only:

- That Cloud Run counts requests from the Shared VPC network as internal. Google documents it for a
  service that sends its own traffic to that network, as this one does.
- That the service agent's grants from `account` are enough for the subnet.
- The longest name and the four minutes.
- Which registries Cloud Run pulls from, and that its service agent needs
  `roles/artifactregistry.reader` on a repository in another project.

- That the deploy identity's `roles/run.admin` lets it grant `roles/run.invoker` on a service.
- That the company's organization policies let each caller in. `iam.allowedPolicyMemberDomains` may
  refuse one from outside.

That protection blocks the repair of a failed first start was tried with the real provider against a
stand-in for Google's API.

It calls `gcp/names` by relative path. `item.yaml` cannot list it under `uses`, because a module may
only use lower tiers: when `gcp/names` changes, give this module a new version too.
