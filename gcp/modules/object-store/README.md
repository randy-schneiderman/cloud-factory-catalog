# gcp/object-store

A private Cloud Storage bucket in the boundary's region.

| Input | Meaning |
|---|---|
| `context` | as the factory passes it to an item |
| `name` | the resource part of the bucket name |
| `archive_after_days` | move objects to `ARCHIVE` this many days after they are written. Default `null`: never |

Outputs: `bucket` (the name) and `url` (`gs://<name>`).

- Uniform bucket-level access, public access prevention enforced.
- Versioned, with a 30-day soft delete. A bucket that holds objects is not destroyed.
- Old versions are kept until someone deletes them, so storage grows with every overwrite.
- It grants nobody access to the bucket. The item that uses it does.
- It enables the Storage API and leaves it on at destroy.
- Reading storage always needs sign-in, but the bucket is not limited to the company network:
  teams and pipelines load data from outside it.

The bucket name follows the naming pattern, cut to 63 characters by `gcp/names`. Bucket names are
unique worldwide: if the name is taken, the apply fails and no suffix is added.

It calls `gcp/names` by relative path. `item.yaml` cannot list it under `uses`, because a module
may only use lower tiers: when `gcp/names` changes, give this module a new version too.
