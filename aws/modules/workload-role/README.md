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

- A role whose name would start with `factory`, in any letter case, is refused: those names are
  the factory's own.
- The trust policy limits `bedrock`, `dlm`, `ecs-tasks` and `eks` to this account with
  `aws:SourceAccount`. All others are **not** limited, among them `ec2`, `ecs`, `backup` and
  `pods.eks`: EC2 sends no source account, and for the rest it is not confirmed that they do.
- `eks` and `pods.eks` may also tag the session (`sts:TagSession`).

Which services send `aws:SourceAccount`, and which need `sts:TagSession`, comes from AWS
documentation and is not proven live.
