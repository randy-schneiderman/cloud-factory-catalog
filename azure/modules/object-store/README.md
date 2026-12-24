# object-store

A storage account with private containers.

| Input | Meaning |
|---|---|
| `context`, `resource_group` | where it is made |
| `name` | short name of the store, such as `data` |
| `containers` | names of the containers |
| `data_lake` | Data Lake Storage Gen2. Default `false` |
| `archive_after_days` | move blobs to the archive tier this long after their last change. Default: never |
| `archive_containers` | archive only the blobs of these containers. Default: all |
| `public_access` | reachable from outside the company network, with a sign-in. Default `true` |
| `expire_after_days` | delete current blobs this long after their last change. Must be more than `archive_after_days`. Default: never |

Outputs: `id`, `name`, `blob_endpoint`.

## What it sets

- Sign-in with Entra ID only: shared keys and local users are off. The `azurerm` provider must
  have `storage_use_azuread = true`, which the factory sets.
- Nothing can be read without sign-in. HTTPS with TLS 1.2 or later only.
- Deleted blobs and containers can be restored for 30 days.
- With `data_lake`, a blob that is overwritten is probably lost: without versions, soft delete
  covers deletion only. Not proven live.
- Old versions of blobs are deleted by a lifecycle rule once they are 30 days old. The age counts
  from when the version was written, not from when it was replaced, so an old blob's version can
  go right after it is overwritten. It can still be restored for 30 days after that. With
  `data_lake` there are no versions: Azure does not offer versioning on a data lake.
- Unfinished uploads need no rule: Azure itself discards blocks that are not committed within 7
  days.
- Locally redundant storage (`LRS`): copies in one datacentre, none in another zone or region.

**Unless `public_access` is `false`, it is not limited to the company network.** Every request needs
sign-in, but the account can be reached from outside, so that teams and pipelines can load data. With
`public_access` set to `false`, the caller gives it private endpoints.

## What the apply needs

Whoever applies must hold the blob and queue data roles that `boundary` grants the deploy identity.

With the provider version tested, the account, its containers and its rules are made through Azure
Resource Manager, and no data address (such as `<name>.blob.core.windows.net`) is called, so the
apply needs no network path to them, also with `public_access = false`. Seen against a local
stand-in for Azure only. If Azure's real answers make the provider call one, an apply from outside
the company network fails on an account with `public_access = false`. Not proven live.

## The account name

The account's name is made from the naming pattern and `name` with [`names`](../names/README.md),
which this module calls: lower case, letters and digits only, at most 18 characters. Six
characters of a hash of the subscription ID (`context.boundary.cloud_id`) follow. For
`acme-orders-dev-{resource}` and `docs` it starts with `acmeordersdevdocs`.

The name has to be unique in all of Azure. Stores named `a-b` and `ab` in one boundary get the
same name unless it is long enough to be cut.

## Archive and expiry

An expired blob can still be restored for at least 30 days. An archived blob cannot be read until it
has been moved back, which can take hours.

Not proven live, and known from Azure's documentation only: how the lifecycle rules behave, also
on append blobs; that soft delete covers what they delete; that unfinished blocks are discarded
after 7 days; that Azure accepts these settings on a data lake; that the archive tier is offered in
the chosen region; and that the deploy identity can make the account and containers with shared
keys off.
