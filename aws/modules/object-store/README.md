# object-store

An S3 bucket: versioned, encrypted with S3 keys (SSE-S3), all public access blocked, and every
request over plain HTTP denied by its policy.

| Input | Meaning |
|---|---|
| `context` | as the factory passes it |
| `name` | name of the bucket within the boundary: letters, digits and hyphens |
| `archive_after_days` | move objects to S3 Glacier Instant Retrieval after this many days. Default `null`: never |
| `expire_after_days` | delete current objects after this many days; more than `archive_after_days` when both are set. Default `null`: never |

Outputs: `bucket`, `arn`.

The bucket is named by the boundary's pattern with `<name>-<account ID>`, in lower case, at most 63
characters. A longer name is cut and ends in a hash, so it may no longer show the whole account ID.

Limits:

- Using the bucket always needs sign-in, but it is not limited to the company network.
- Every bucket stops unfinished multipart uploads after 7 days, and deletes old versions 30 days
  after they were replaced or deleted. So an overwritten or deleted object can be recovered for 30
  days, no longer. Old versions are not archived.
- An object deleted by `expire_after_days` becomes an old version, so it is gone 30 days later.
- With S3's default, objects under 128 KB are not moved to the archive class.
- A bucket has one lifecycle configuration, and this module owns it. An item must not add another.
- A bucket that still holds objects or old versions cannot be destroyed. By the time S3 refuses,
  Terraform has taken off the bucket's versioning, lifecycle rules and HTTPS rule. The public access
  block stays (`skip_destroy`). The next run with the item back in the spec sets the rest again.

S3's behaviour here comes from AWS documentation and is not proven live.
