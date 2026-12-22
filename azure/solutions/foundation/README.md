# azure/foundation

The management group hierarchy and the company's own Azure Policy definitions. The factory runs it
once for the tenant; teams are not offered it. It applies no guardrails and grants no access.

| Input | Meaning |
|---|---|
| `company` | short name. Every management group's name starts with it |
| `starting_point` | `new` builds under `org.root_id`; `existing` under `org.parent_id`, and nowhere else |
| `org` | `parent_id`, a management group's full ID, is required for `existing` and ignored for `new` |
| `hierarchy` | the management groups, as paths such as `workloads/prod` |
| `policies` | `{name, place, document}`, `document` being the text of the policy's file |
| `tags` | not used: management groups and policies take no tags |

Output: `place_ids`, path to `/providers/Microsoft.Management/managementGroups/<name>`, for the
paths listed in `hierarchy`.

## Management groups

- `a/b` is the group `b` under `a`, whether `a` is listed or not. An unlisted `a` is made, but has
  no entry in `place_ids` and can hold no policy of the company spec.
- A group is named `<company>-<path>`, with `-` for `/`: `acme-workloads-prod`. It is shown as the
  last part of its path, `prod`.
- A name is at most 90 characters and unique in the whole tenant. Places such as `a/b` and `a-b`,
  which would give one name, are refused. A group of the same name that is already in the tenant is
  not taken over: the apply stops.
- At most five levels. Azure allows six levels of management groups below the tenant's root group,
  so with `existing`, `org.parent_id` must not be deeper than the first level for a path of five.
  The module does not know how deep it is: the apply stops.
- Which subscriptions are in a group is `account`'s business. This module leaves it alone.

### Removing or renaming a place

In 0.1.0 a place can't be renamed or removed through the pipeline. The plan stops, on purpose,
before any policy is deleted. A route through the pipeline is planned.

A group's name comes from its path and can't be changed in Azure, so a renamed place is one group
removed and another added.

- A rename needs, by the platform owner: the new groups made, subscriptions moved to them, and the
  old groups taken out of the Terraform state (`terraform state rm`) and deleted. Moving state
  addresses is not enough. Not proven live.
- A removal needs an exception by the platform owner.

Changing `starting_point` or `org.parent_id` later moves the whole tree: the top groups get the new
parent and keep everything under them. Not proven live.

## Policies

A document is the `properties` object of an Azure Policy definition, as JSON, such as:

```json
{
  "mode": "Indexed",
  "policyRule": {"if": {"field": "location", "equals": "westus"}, "then": {"effect": "deny"}}
}
```

Each policy is one definition and one assignment, both at the management group of its `place`. The
assignment enforces, at that group and everything below it.

- Passed on: `displayName`, `description`, `mode`, `metadata`, `parameters`, `policyRule`.
  `policyType` may be there if it is `Custom`. `mode` and `policyRule` are required. Without
  `displayName` the policy's `name` is shown.
- A parameter takes `type`, `allowedValues`, `defaultValue` and `metadata`.
- Nothing is dropped. The plan stops, naming the policy, on any other field (`version`, `versions`,
  `id`, `systemData` and a whole definition with its `properties` included: remove them from an
  export), on a value of the wrong type, on a field written twice, and on a place that is not in
  `hierarchy`.

### What it can't assign

- **A parameter without a `defaultValue`.** The module passes no values, so give each parameter a
  default.
- **Effects other than** `addToNetworkGroup`, `append`, `audit`, `auditIfNotExists`, `deny`,
  `denyAction`, `disabled` and `manual`. In particular `deployIfNotExists` and `modify` need an
  identity, a location and role grants on the assignment, which this module does not make: without
  them the policy would change nothing. An effect that is a parameter counts with its default.
  Other expressions as the effect are refused.
- Policy set definitions (initiatives) and built-in policies.

### Names

The policy's `name` in the company spec is the definition's name (at most 64 characters) and the
assignment's (at most 24). A longer one is cut and ends in a hash of the whole name, with
[`names`](../../modules/names/README.md). A name holds letters, digits, spaces, hyphens,
underscores and dots, and does not start or end with a space or dot. Two names that differ only in
case are refused.

Renaming a policy deletes it and makes a new one, so for a short while it may not be enforced.
Changing its `place` does the same. Taking it out of the spec deletes it.

Whether Azure accepts a rule is checked only when it is applied. Azure may also refuse a change to
a definition in use, such as a parameter removed or renamed.

## Before the first run

The factory's identity may create management groups under the parent, and define and assign policies
on them.

## Not proven live

Everything here: the tests use a simulated provider. In particular, known only from documentation
or memory:

- the limits of 64 characters for a definition's name and of six levels of management groups
- that a group of the same name already in the tenant is not taken over
- that a definition can be assigned right after it is made, and a group used right after it is made.
  If not, apply again
- that the provider passes parameters on as written, and that what Azure adds to `metadata` does not
  show as a change on the next apply
- that the effects listed need no identity
