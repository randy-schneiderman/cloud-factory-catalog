# gcp/data-landing-zone

A place for incoming data: a landing bucket, a curated bucket and a BigQuery dataset for the
curated tables, each with an identity that may do one thing.

| Setting | Meaning | Default |
|---|---|---|
| `name` | keeps two uses in one boundary apart | `data` |
| `archive_after_days` | move files in landing to `ARCHIVE` this many days after they are written, 30 to 3650 | 90 |

| Output | Meaning |
|---|---|
| `landing_storage` | name of the landing bucket |
| `curated_storage` | name of the curated bucket |
| `warehouse` | the curated dataset, as `projects/<project>/datasets/<dataset>`. In SQL: `<project>.<dataset>` |

## What it builds

- Two buckets from [`object-store`](../../modules/object-store/README.md): private, versioned, with
  30 days of soft delete. Only landing has the move to `ARCHIVE`. No current file expires.
- One dataset, in the boundary's region. Its ID is the naming pattern with `<name>-curated`, `-`
  written as `_`. [`names`](../../modules/names/README.md) makes it.
- Three service accounts from [`workload-identity`](../../modules/workload-identity/README.md),
  without keys, named after `<name>-ingest`, `<name>-transform` and `<name>-read`:

| Identity | Landing bucket | Curated bucket | Dataset | On the project |
|---|---|---|---|---|
| ingest | adds files: `roles/storage.objectCreator`. It cannot read, replace or delete them | nothing | nothing | nothing |
| transform | reads: `roles/storage.objectViewer` | reads and writes files: `roles/storage.objectUser` | reads and writes tables: data editor (`WRITER`) | `roles/bigquery.jobUser` |
| reader | nothing | nothing | reads tables: data viewer (`READER`) | `roles/bigquery.jobUser` |

`jobUser` lets an identity run queries and loads, at the project's cost. It gives no data.

- It enables the BigQuery API, and through the modules the Storage, IAM and Resource Manager APIs.

A service account ID is cut to 30 characters, so a long one ends in a hash. Another use in the
boundary named, say, `data-read` would ask for the same account as this item's reader: the second
one fails to apply.

## Before you use it

- **Nothing can act as these identities yet.** The deploy identity cannot change who may use a
  service account. The platform team attaches one to a workload in the project, or grants
  `roles/iam.serviceAccountUser` or `roles/iam.serviceAccountTokenCreator` on it to who needs it.
- A file that lands again under the same name is refused, since ingest cannot replace one.
- A file in `ARCHIVE` can still be read at once, but reading costs more, and Google charges for 365
  days even if it is deleted sooner.

## Who else can reach the data

- **The dataset's list is the whole list.** It holds the project's owners, transform and reader.
  Without it, Google would let everyone with `roles/viewer` on the project read the tables and
  everyone with `roles/editor` write them. So **the people the factory gives read access cannot
  query the data.** An entry added to the dataset by hand, an authorized view included, is removed
  by the next run.
- **They can likely read the files, though.** Google gives a new bucket's content to the project's
  viewers, editors and owners through its "legacy" bucket roles. `object-store` adds no grant that
  removes them, and this item cannot.
- Anyone with a data role on the whole project reaches the data: the pipeline's deploy identity
  (`roles/storage.admin`, `roles/bigquery.admin`), and whoever the platform team grants such a
  role, `roles/storage.objectViewer` or `roles/bigquery.dataEditor` included.
- Nothing is open to `allUsers` or `allAuthenticatedUsers`. Reading needs sign-in, but neither the
  buckets nor BigQuery are limited to the company network.

## Getting data back

| Lost | Way back |
|---|---|
| a file deleted or replaced | its old version, for 30 days; then soft delete, 30 more |
| rows changed or a table deleted | BigQuery's time travel, 7 days |

## Changing it later

**Never change `name`.** It would mean new, empty resources; the plan is refused at the dataset and
nothing changes.

| Setting | What a change does |
|---|---|
| `archive_after_days` | changes the landing bucket's rule in place. Files already in `ARCHIVE` stay there |

## Removing it

**Taking the item out of the app spec does not finish, even when it holds no data.** The run stops
at the dataset, which is set never to be deleted by a run, before anything else is destroyed: the
buckets, the identities and every grant stay. Put the item back and apply; nothing changes.

To remove it on purpose, ask the platform team. Everything in it is then gone for good after the
recovery times above.

1. Stop what writes to it, and copy out what you need.
2. Delete the dataset by hand: `bq rm -r -d PROJECT:DATASET`.
3. Empty both buckets, old versions included:
   `gcloud storage rm --all-versions "gs://BUCKET/**"`.
4. Take the item out and run the pipeline. It removes the grants, identities and buckets. The APIs
   stay on.

A run between steps 2 and 4 with the item still in the spec makes the dataset anew, empty: delete
it again. If a bucket still holds something at step 4, the run stops there with the grants and
identities already removed: empty it and run again.

## Not proven live

The tests use a simulated provider. The real provider was also run against a local stand-in for
Google's APIs, with no call to Google: the apply and a second plan with no change, a new
`archive_after_days`, a new `name`, removing the item with and without data, and deleting the
dataset or a bucket by hand. The stand-in answers as we think Google does. From Google's
documentation or from memory only:

- What Google's default entries on a dataset and a bucket give, the legacy bucket roles included.
- That Google takes this list of entries with project owners as the only owner, and adds none of
  its own.
- That a dataset with tables, and a bucket with files, refuse to be deleted.
- A grant to a service account made just before may fail, since Google takes a while to see it. Run
  the pipeline again.
- That the deploy identity's roles are enough for all of it.
- The times for getting data back, and the commands above.
