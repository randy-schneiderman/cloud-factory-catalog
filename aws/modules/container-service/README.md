# container-service

One container on ECS Fargate, behind an internal load balancer in the company's network, with an
identity of its own.

**Traffic to the load balancer is unencrypted HTTP until you give a certificate.** From the load
balancer to the container it is always HTTP.

| Input | Meaning |
|---|---|
| `context` | as the factory passes it. `network` must be set |
| `name` | name of the service within the boundary |
| `image` | container image, for x86-64 |
| `port`, `health_path` | where the container listens, and the path that answers with a status from 200 to 299 when it is healthy |
| `size` | `small` 0.5 vCPU and 1 GB, `medium` 1 vCPU and 2 GB, `large` 2 vCPU and 4 GB |
| `variables` | environment variables. Never a secret: whoever may read the task definition sees them |
| `statements` | IAM statements of what the container may do, as a list |
| `certificate_arn` | ACM certificate for HTTPS, of the same account and region. Default `null`: HTTP |
| `security_group_ids` | further security groups for the container. Default none |

Outputs: `url`, `role_arn` (the role the app runs as), `security_group_id` (the containers' group).

It makes a cluster, a service with one container, a log group kept for 30 days, the load balancer with
one listener, two security groups and, through `workload-role`, two roles with the permissions
boundary:

| Role | Rights |
|---|---|
| `<name>-exec` | AWS's `AmazonECSTaskExecutionRolePolicy`: pull images from ECR, write logs |
| `<name>` | `statements` only |

**Nothing here is proven live.** What AWS does comes from excerpts of its documentation and from other
people's reports.

## Who can reach it

| From | To | Port |
|---|---|---|
| the address ranges of the network's subnets, as the request names them | the load balancer | 80, or 443 with a certificate |
| the load balancer | the containers | `port` |
| the containers | anywhere the network's routes lead | any |

Nothing has a public address. **Callers elsewhere in the company, such as over a VPN or from another
subnet, are not let in**: the factory knows the network by its subnets only.

## HTTPS

With `certificate_arn` the load balancer listens on 443 only, with TLS 1.2 or 1.3. `url` holds the load
balancer's own AWS name, which your certificate does not cover. So give the load balancer a DNS name
from the certificate, and call that. Adding or removing the certificate closes the other port at once.

## The network

- It needs subnets in two zones, or the plan stops. The load balancer uses one subnet of each zone, the
  first by ID; the containers use all. AWS asks for a /27 or larger with 8 free addresses in each.
- The subnets need a way to the image registry, CloudWatch Logs and every AWS service the app calls,
  through NAT or VPC endpoints. Without one no container starts.
- The subnets belong to another account. AWS lets this account make load balancers and containers there,
  but not use the owner's security groups. So the groups here belong to this account.

## Limits

- One container, with no scaling. A new version starts beside the old one, which stops once the new one
  is healthy.
- A new version that does not become healthy is rolled back, and the run fails. The run waits for
  that up to 20 minutes. A first version has nothing to go back to.
- Earlier task definitions stay in the account, also after the service is removed.
- The load balancer has no deletion protection, since it holds no data. If it is replaced, `url` changes.
