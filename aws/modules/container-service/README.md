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
| `certificate_arn` | ACM certificate for HTTPS, of the same account and region. Needs `hostname`. Default `null`: HTTP |
| `hostname` | DNS name that the certificate covers. Needs `certificate_arn`. Default `null` |
| `client_cidrs` | private IPv4 ranges that may call, beside the network's subnets. Default none |
| `security_group_ids` | further security groups for the container. Default none |

Outputs: `url`, `role_arn` (the role the app runs as), `security_group_id` (the containers' group).

It makes a cluster, a service with one container, a log group kept for 30 days, the load balancer with
one listener, two security groups and, through `workload-role`, two roles with the permissions
boundary:

| Role | Rights |
|---|---|
| `<name>_exec` | AWS's `AmazonECSTaskExecutionRolePolicy`: pull images from ECR, write logs |
| `<name>` | `statements` only |

**Nothing here is proven live.** What AWS does comes from excerpts of its documentation and from other
people's reports.

## Who can reach it

| From | To | Port |
|---|---|---|
| the address ranges of the network's subnets, as the request names them, and `client_cidrs` | the load balancer | 80, or 443 with a certificate |
| the load balancer | the containers | `port` |
| the containers | anywhere the network's routes lead | any |

Nothing has a public address. Callers elsewhere in the company, such as over a VPN or from another
subnet, are let in only by `client_cidrs`. It takes ranges inside `10.0.0.0/8`, `172.16.0.0/12`,
`192.168.0.0/16` and `100.64.0.0/10`, and no others. The network's routes must lead there and back too.

## HTTPS

With `certificate_arn` and `hostname` the load balancer listens on 443 only, with TLS 1.2 or 1.3, and
`url` is `https://<hostname>`. One without the other is refused. Nothing checks that the certificate
covers `hostname`.

**`url` works only once your network or DNS team points `hostname` at the load balancer**, with a CNAME
or alias record. This module makes no DNS record. The load balancer's own name:

```sh
aws elbv2 describe-load-balancers --region <region> --query 'LoadBalancers[].[LoadBalancerName,DNSName]'
```

The record must follow if the load balancer is ever replaced, or removed and made again.

**Adding or taking away the certificate** changes, in this order: the new listener is made, on 443 or 80;
the security group's rules move from the old port to the new; the old listener goes. Callers of the old
address are cut off once the rules move, and the new address works from then on. If AWS refuses the new
listener, over a certificate that is not issued yet for example, the run fails there and the old address
keeps working. Another certificate is swapped in place.

This was tried with the real provider against a stand-in for AWS that refuses a TLS policy on HTTP, both
ways, and with a refused certificate that is then corrected or taken out again.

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
- A new version that does not become healthy is rolled back by ECS, within the 20 minutes the run waits.
  The run then fails: the provider looks up how the deployment ended, and this module also compares the
  version that runs with the new one. **Neither is proven live.** A first version has nothing to go back to.
- Earlier task definitions stay in the account, also after the service is removed.
- The load balancer has no deletion protection, since it holds no data. If it is replaced, its own name changes.
- A security group takes 60 inbound rules by default. Each subnet of the network and each of `client_cidrs`
  is one: join small ranges into larger ones, or ask the platform team to raise the account's quota.
- AWS takes no load balancer whose name starts with `internal-`. So a company whose naming pattern starts
  that way can't use this module.
