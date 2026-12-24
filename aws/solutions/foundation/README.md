# foundation

The organization-wide part of the factory on AWS: the OUs of the company's hierarchy, and the
company's own service control policies (SCPs) on them. The factory runs it; teams do not.

It applies no guardrails of the factory's and grants no access: `account` does both.

| Input | Meaning |
|---|---|
| `company` | short name of the company. Not used here |
| `starting_point` | `new` or `existing` |
| `org` | `root_id`, `billing_id` and, if set, `parent_id`: the OU to build under |
| `hierarchy` | every place, as paths such as `workloads/prod` |
| `policies` | `{name, place, document}`: an SCP for the OU of `place`, which must be in `hierarchy` |
| `tags` | company tags. The provider's `default_tags` apply them |

Output: `place_ids`, each path of `hierarchy` to its OU ID.

## First-time setup

Before the first run, someone enables the `SERVICE_CONTROL_POLICY` policy type on the
organization root, once, in the management account:

```sh
aws organizations enable-policy-type --root-id <root ID> --policy-type SERVICE_CONTROL_POLICY
```

The organization needs all features, not only consolidated billing. This module does not manage
the organization itself, so it never takes over an existing one.

## What it creates

- An OU for every path and every parent of one. `workloads/prod` also creates `workloads`, which
  is not in `place_ids` unless it is listed.
- OUs go under `org.parent_id` if it is set, or else under the root. With an existing
  organization `parent_id` is required and must be an OU ID, and nothing is created anywhere else.
- At most five levels below the root, so at most four below an OU.
- One SCP for each policy, named as the policy, attached to the OU of its place.

## Policies

The document is sent to AWS as written. These stop the plan and name the policy: it is not a
JSON object, it is over 10,240 characters (spaces and line breaks count), its place is not in
`hierarchy`, or a place has more than 9 policies (AWS allows 10, and `FullAWSAccess`, which AWS
attaches to every new OU, is one). Nothing else in a document is checked: AWS checks the rest
when the policy is created.

## Limits

- **A policy can lock out the factory.** An SCP binds every role in the accounts below it,
  `FactoryAdmin` included. Exempt it in your own deny statements.
- SCPs never bind the management account.
- An OU that already exists under the same parent with the same name is not taken over: the
  apply fails.
- A policy name already used by another SCP of the organization makes the apply fail.
- **Moving a policy** to another place attaches it there before it detaches it from the old one.
  So swapping policies between two places that both have 9 can briefly exceed AWS's limit and
  fail: move them in two changes.
- **Do not rename a policy in one change.** The name is what Terraform knows it by, so the old one
  can be detached and deleted before the new one is attached, and stays gone if AWS refuses the new
  document. Either add the policy under its new name in one change and remove the old one in the
  next, or first move both state addresses:
  `'module.foundation.aws_organizations_policy.this["old"]'` and
  `'module.foundation.aws_organizations_policy_attachment.this["old"]'` to `...this["new"]`, with
  `terraform state mv`. Not proven live.
  - Where the place already has nine policies, only the second way works: the plan refuses a tenth, so
    the new name can't be added before the old one is removed. Move the two addresses first, then change
    the name in the company spec and apply, with no other run in between: it is updated in place.
- **In 0.1.0 a place cannot be renamed or removed through the pipeline.** Every OU has
  `prevent_destroy`, so the plan stops, on purpose, before any policy is touched. A route through
  the pipeline is planned.
  - A rename keeps everything if the state addresses are moved first, for the place and every
    place below it, with `terraform state mv`, such as
    `'module.foundation.aws_organizations_organizational_unit.level1["old"]'` to `...["new"]`.
    Not proven live.
  - A removal needs an exception by the platform owner.

The quotas, the policy type and AWS's behaviour here come from documentation and are not proven
live.
