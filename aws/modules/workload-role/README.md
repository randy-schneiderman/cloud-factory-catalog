# workload-role

An IAM role that an AWS service assumes. It carries the permissions boundary
`factory-permissions-boundary`, which `boundary` creates, and is named by the boundary's pattern.

| Input | Meaning |
|---|---|
| `context` | as the factory passes it |
| `name` | name of the role within the boundary |
| `services` | service principals that may assume it |
| `statements` | statements of its own policy. Default none |
| `managed_policy_arns` | managed policies to attach. Default none |

Outputs: `role_arn`, `role_name`.

- All `statements` must have the same shape, or Terraform refuses them as "all list elements must
  have the same type". Write `Action` and `Resource` as lists, and give either every statement a
  `Condition` with the same operators and keys, or none.
- The trust policy limits `bedrock`, `dlm` and `ecs-tasks` to this account with
  `aws:SourceAccount`. Other services are not limited: EC2 sends no source account, and for the
  rest it is not confirmed that they do.
- `eks` and `pods.eks` may also tag the session (`sts:TagSession`).

Which services send `aws:SourceAccount`, and which need `sts:TagSession`, comes from AWS
documentation and is not proven live.
