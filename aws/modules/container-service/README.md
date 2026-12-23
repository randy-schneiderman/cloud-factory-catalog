# container-service

One container on ECS Express Mode (Fargate), behind an internal HTTPS load balancer in the company's
network, with an identity of its own.

| Input | Meaning |
|---|---|
| `context` | as the factory passes it. `network` must be set |
| `name` | name of the service within the boundary |
| `image` | container image, for x86-64 |
| `port`, `health_path` | where the container listens, and the path that answers when it is healthy |
| `size` | `small` 0.5 vCPU and 1 GB, `medium` 1 vCPU and 2 GB, `large` 2 vCPU and 4 GB |
| `variables` | environment variables. Never a secret: whoever may read the service sees them |
| `statements` | IAM statements of what the container may do, as a list |
| `security_group_ids` | further security groups for the container. Default none |

Outputs: `url`, `role_arn` (the role the app runs as), `security_group_id` (the containers' group).

It makes a cluster, a log group kept for 30 days, a security group and, through `workload-role`, three
roles with the permissions boundary:

| Role | Assumed by | Rights |
|---|---|---|
| `<name>-exec` | `ecs-tasks` | AWS's `AmazonECSTaskExecutionRolePolicy`: pull images from ECR, write logs |
| `<name>-infra` | `ecs` | AWS's `AmazonECSInfrastructureRoleforExpressGatewayServices`: make the load balancer, its certificate, security groups and scaling |
| `<name>` | `ecs-tasks` | `statements` only |

**Nothing here is proven live.** What AWS does comes from excerpts of its documentation and from other
people's reports.

## The network

- It needs subnets in two zones, or the plan stops.
- **The load balancer is internal only if no subnet leads to an internet gateway.** Express Mode has no
  setting for it. The plan stops if a subnet hands out public addresses. It cannot see every route, so
  the run also fails if AWS then reports a public address. By then the load balancer exists: remove it.
- The subnets need a way to the image registry, CloudWatch Logs and every AWS service the app calls,
  through NAT or VPC endpoints. Without one no container starts.
- The subnets belong to another account. AWS lets this account use them, but not the owner's security
  groups. So the group is made here, in the shared network, and belongs to this account. Whether
  Express Mode works in shared subnets is not documented where we looked.
- Express Mode services in one VPC share a load balancer, up to 25 of them. The first one decides its
  subnets, so later ones must use the same zones.

## Limits

- Express Mode is reported to add its own rule from the load balancer to the containers' security
  group. Terraform does not manage that rule. A report from December 2026 says a rollout can take it
  away, which leaves the service unreachable.
- Its load balancer's own security group is out of reach here, and is reported to let in ports 80 and
  443 from anywhere that has a route to it.
- What Express Mode makes itself may not carry the boundary's tags.
- It runs 1 to 20 containers, the default of Express Mode.
- The run waits until the app is healthy, up to 30 minutes. An app that never is fails it.
- The infrastructure role cannot be changed later: another `name` makes a new service.
