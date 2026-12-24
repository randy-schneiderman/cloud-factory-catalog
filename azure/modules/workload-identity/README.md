# workload-identity

A user-assigned managed identity for a workload, and the roles it is given.

| Input | Meaning |
|---|---|
| `context`, `resource_group` | where it is made |
| `name` | name of the identity, used as it is. It must not start with `factory`, which is the factory's own |
| `grants` | map of a label to `{scope, role}`. `scope` is a resource ID, `role` the role's name |

Outputs: `id`, `client_id`, `principal_id`, and `grants`: the roles given here, as the same map of a label to
`{scope, role}`. A calling item's tests assert on it, so that a role added there does not go unseen. It
shows nothing that was granted elsewhere.

- The identity has the roles in `grants` and no others from this module. Grant data roles on the
  item's own resources. A scope that is a whole subscription, a management group or `/` is
  refused.
- `role` is a name, such as `Storage Blob Data Reader` or `factory-subnet-join-<boundary ID>`, not
  an ID.
- The deploy identity may grant only the roles listed in its condition. A role that is not on the
  list has to be added to `boundary` first.
- There is no password or key. A workload outside Azure's own services, such as a pod, needs a
  federated credential on `id`, which the calling item makes.

Not proven live: that a role works as soon as the apply ends. Azure's documentation says a new
role assignment can take some minutes.
