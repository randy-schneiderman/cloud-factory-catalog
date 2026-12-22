# gcp/object-store

A private Cloud Storage bucket in the boundary's region.

| Input | Meaning |
|---|---|
| `context` | as the factory passes it to an item |
| `name` | the resource part of the bucket name |
| `archive_after_days` | move objects to `ARCHIVE` this many days after they are written. Default `null`: never |
| `expire_after_days` | delete objects this many days after they are written. Must be greater than `archive_after_days` when both are set. Default `null`: never |

Outputs: `bucket` (the name) and `url` (`gs://<name>`).

- Uniform bucket-level access, public access prevention enforced.
- Versioned, with a 30-day soft delete.
- Old versions are deleted 30 days after they are replaced or deleted, and then stay in soft
  delete for 30 more.
- Unfinished multipart uploads are stopped after 7 days.
- A bucket that holds objects is not destroyed. An empty one can be.
- It grants nobody access to the bucket. The item that uses it does.
- It enables the Storage API and leaves it on at destroy.
- Reading storage always needs sign-in, but the bucket is not limited to the company network:
  teams and pipelines load data from outside it.

The bucket name is the naming pattern, `-` and the first 6 hex characters of the SHA-256 of the
project ID, cut to 63 characters by `gcp/names`. The hash keeps two projects with the same pattern
from asking for the same name. The name must be lower-case letters, digits and hyphens.

Not proven live:

- Bucket names are unique worldwide. If someone else holds the name, the apply fails; no other
  suffix is tried.
- The Storage API is used right after it is enabled. Google may not see that at once, so a first
  apply can fail and succeed on a second.

It calls `gcp/names` by relative path. `item.yaml` cannot list it under `uses`, because a module
may only use lower tiers: when `gcp/names` changes, give this module a new version too.
