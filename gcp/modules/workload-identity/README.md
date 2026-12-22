# gcp/workload-identity

A service account for one workload, with the project roles it needs. It has no key.

| Input | Meaning |
|---|---|
| `context` | as the factory passes it to an item |
| `name` | the resource part of the account ID |
| `project_roles` | roles granted on the project. Default none. `roles/owner`, `roles/editor`, `roles/resourcemanager.projectIamAdmin` and `roles/iam.*` are refused |

Outputs: `email`, and `member` (`serviceAccount:<email>`).

- The account ID follows the naming pattern, cut to 30 characters by `gcp/names`. One shorter
  than 6 characters gets `-` and a 6-character hash. One that starts with `factory` is refused.
- It enables the IAM and Resource Manager APIs and leaves them on at destroy.
- Grants use `google_project_iam_member`, so nobody else's access is touched.
- A project role covers every resource of its kind in the project. Grant a role on the one
  resource instead where that is possible: `roles/storage.objectViewer` on the project reaches
  every bucket, the Terraform state bucket included.
- The deploy identity may grant only the roles that `gcp/boundary` lists. Any other role in
  `project_roles` fails when the pipeline applies.

Not proven live: Google documents that a new service account takes a while to be visible
everywhere, so a grant made right after creating it may fail and succeed on a second apply.

It calls `gcp/names` by relative path. `item.yaml` cannot list it under `uses`, because a module
may only use lower tiers: when `gcp/names` changes, give this module a new version too.
