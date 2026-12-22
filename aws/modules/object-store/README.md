# object-store

An S3 bucket: versioned, encrypted with S3 keys (SSE-S3), all public access blocked, and every
request over plain HTTP denied by its policy.

| Input | Meaning |
|---|---|
| `context` | as the factory passes it |
| `name` | name of the bucket within the boundary: letters, digits and hyphens |
| `archive_after_days` | move objects to S3 Glacier Instant Retrieval after this many days. Default `null`: never |

Outputs: `bucket`, `arn`.

The bucket is named by the boundary's pattern with `<name>-<account ID>`, in lower case, at most 63
characters. A longer name is cut and ends in a hash, so it may no longer show the whole account ID.

Limits:

- Using the bucket always needs sign-in, but it is not limited to the company network.
- Old versions are kept forever and are not archived.
- With S3's default, objects under 128 KB are not moved to the archive class.
- A bucket has one lifecycle configuration. An item that adds its own rules must leave
  `archive_after_days` at `null`.
- A bucket that still holds objects or old versions cannot be destroyed.

S3's behaviour here comes from AWS documentation and is not proven live.
