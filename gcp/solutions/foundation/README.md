# gcp/foundation

The folder hierarchy and the company's own organization policies. The factory runs it once for the
organization; teams are not offered it. It applies no guardrails and grants no access.

| Input | Meaning |
|---|---|
| `starting_point` | `new` builds under `org.root_id`; `existing` under `org.parent_id`, and nowhere else |
| `org` | `parent_id` is required for `existing` and ignored for `new` |
| `hierarchy` | the folders, as paths such as `workloads/prod` |
| `policies` | `{name, place, document}`, `document` being the text of the policy's file |
| `company`, `tags` | not used: folders and organization policies take no labels |

Output: `place_ids`, path to `folders/<number>`, for the paths listed in `hierarchy`.

## Folders

- `a/b` is the folder `b` under `a`, whether `a` is listed or not. An unlisted `a` is made, but
  has no entry in `place_ids` and can hold no policy of the company spec.
- At most five levels. Each part of a path is a folder's name: at most 30 characters, letters,
  digits, spaces, hyphens and underscores, starting and ending with a letter or digit.
- With `existing`, a folder of the same name must not already be under `org.parent_id`: Google
  Cloud refuses two of one name side by side.

### Removing or renaming a place

The plan stops, and nothing changes. A renamed place is a new folder, since folders are known by
their path, and the projects in the old one would stay there without the company's policies. To
do it anyway, an operator of the factory takes the old folder, every folder below it and their
policies out of the foundation's state (`terraform state rm`), applies, moves the projects and
deletes the old folder by hand. Its policies stay on it until then.

## Policies

A document is Organization Policy v2 `Policy` JSON, its `name` being `policies/<constraint>`. The
module puts it on the folder of its `place`. It maps these fields, spelled as in the API:

- `spec` and `dryRunSpec`, each with `inheritFromParent`, `reset` and `rules`
- in a rule: `enforce`, `allowAll`, `denyAll`, `values` (`allowedValues`, `deniedValues`),
  `condition` (`expression`, `title`, `description`, `location`) and `parameters`

Nothing is dropped. The plan stops, naming the policy, on any other field (`etag`, `updateTime`
and the spellings of Terraform such as `inherit_from_parent` included), on a value of the wrong
type, on a field written twice, and on a place that is not in `hierarchy`. Two policies for one
constraint at one place stop it too: put their rules in one.

Whether the rules suit the constraint is checked by Google Cloud only, when the policy is applied.

A policy is known by its place and constraint, so renaming it in the company spec changes nothing.
Taking it out of the spec deletes it, and the folder inherits again.

## Before the first run

It enables no API, because its root names no project. As part of first-time setup, the project the
factory's identity runs from has `orgpolicy.googleapis.com` and
`cloudresourcemanager.googleapis.com` enabled.

## Not proven live

- Everything here: the tests use a simulated provider.
- That a policy can be set on a folder right after the folder is made. If it fails, apply again.
