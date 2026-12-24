# gcp/data-landing-zone

A place for incoming data: a landing bucket, a curated bucket and a BigQuery dataset for the
curated tables, with grants for the identities you name to load, transform and read.

| Setting | Meaning | Default |
|---|---|---|
| `name` | keeps two uses in one boundary apart | `data` |
| `archive_after_days` | move files in landing to `ARCHIVE` this many days after they are written, 30 to 3650 | 90 |
| `ingest_identities` | gcp only: service accounts that add files to landing | none |
| `transform_identities` | gcp only: service accounts that read landing, write curated files and tables and run jobs | none |
| `reader_identities` | gcp only: who reads curated files and tables and runs jobs | none |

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
- Grants to the identities you name. It makes no identity of its own.

| Named in | Landing bucket | Curated bucket | Dataset | On the project |
|---|---|---|---|---|
| `ingest_identities` | adds files: `storage.objectCreator`. It cannot read, replace or delete them | nothing | nothing | nothing |
| `transform_identities` | reads: `storage.objectViewer`, `storage.bucketViewer` | reads and writes files: `storage.objectUser`, `storage.bucketViewer` | reads and writes tables: data editor (`WRITER`) | `bigquery.jobUser` |
| `reader_identities` | nothing | reads files: `storage.objectViewer` | reads tables: data viewer (`READER`) | `bigquery.jobUser` |

`jobUser` lets an identity run queries and loads, at the project's cost. It gives no data.
`bucketViewer` is for load jobs, which also read the bucket's own settings.

- It enables the BigQuery and Resource Manager APIs, and through the modules the Storage API.
- The buckets and the dataset are encrypted with Google's own keys.

## Naming who may use it

**All three lists are empty by default, so nobody can load or query until someone is named.**

- `ingest_identities` and `transform_identities` take `serviceAccount:<email>` only: no person gets
  write access.
- `reader_identities` also takes `group:` and `user:`. `allUsers`, `allAuthenticatedUsers` and
  `domain:` are refused.
- Another item's `service_identity` output is a bare e-mail: `serviceAccount:` goes before it, and
  the e-mail is written out, since an output can't be wired into a list.
- An account must exist before it is named, or the apply fails. The same one may be in two lists.

## Before you use it

- Whoever only ingests can't replace a file, so one that lands again under the same name is refused.
- A file in `ARCHIVE` can still be read at once, but reading costs more, and Google charges for 365
  days even if it is deleted sooner.
- Read tables with query jobs. The BigQuery Storage Read API, which some libraries use to fetch
  results, needs `roles/bigquery.readSessionUser`, which is not granted.

## Who else can reach the data

- **The dataset's list is the whole list.** It holds the project's owners, transform and reader.
  Without it, Google would let everyone with `roles/viewer` on the project read the tables and
  everyone with `roles/editor` write them. An entry added to the dataset by hand, an authorized view
  included, is removed by the next run.
- **The people the factory gives read access can read the project's logs, but not the data.**
  They see that the buckets and tables exist, but no file and no row. `object-store` takes the
  project's viewers off both buckets.
- The project's owners and editors can still read and change the files, through Google's "legacy"
  owner roles on a bucket. The factory gives nobody `roles/editor`.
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
| `ingest_identities` | adds or removes that identity's right to add files to landing |
| `transform_identities` | adds or removes its grants on both buckets and the dataset, and its right to run jobs, which a reader keeps |
| `reader_identities` | adds or removes its grants on curated and the dataset, and its right to run jobs, which a transform identity keeps |

Two uses that name the same identity share one `roles/bigquery.jobUser` grant on the project. After
removing it from one of them, or taking one out, run the pipeline once more: until then it can't run
queries for the other.

## Removing it

Ask the platform team first. **Taking the item out of the app spec does not finish, even when it holds no data.** The run stops
at the dataset, which is set never to be deleted by a run, before anything else is destroyed: the
buckets and every grant stay. Put the item back and apply; nothing changes.

To remove it on purpose, the platform team helps. Everything in it is then gone for good after the
recovery times above.

1. Stop what writes to it, and copy out what you need.
2. Delete the dataset by hand: `bq rm -r -d PROJECT:DATASET`.
3. Empty both buckets, old versions included:
   `gcloud storage rm --all-versions "gs://BUCKET/**"`.
4. Take the item out and run the pipeline. It removes the grants and buckets. The APIs
   stay on.

A run between steps 2 and 4 with the item still in the spec makes the dataset anew, empty: delete
it again. If a bucket still holds something at step 4, the run stops there with the grants already
removed: empty it and run again.

## Not proven live

The tests use a simulated provider. The real provider was also run against a local stand-in for
Google's APIs, with no call to Google: the apply and a second plan with no change, the lists, an
entry named twice or in all three included, a new `archive_after_days`, a new `name`, removing the
item, and deleting the dataset or a bucket by hand. The stand-in answers as we think Google does.
From Google's documentation or from memory only:

- That a load job needs `storage.buckets.get` on the bucket it loads from, as Google's loading pages
  say, and that `storage.bucketViewer`, a role Google marks as beta, holds it.
- What Google's default entries on a dataset give.
- That Google takes this list of entries with project owners as the only owner, adds none of its
  own, and keeps each entry as written.
- That a dataset with tables, and a bucket with files, refuse to be deleted.
- A grant to a service account made just before may fail, since Google takes a while to see it. Run
  the pipeline again.
- That the deploy identity's roles are enough for all of it.
- The times for getting data back, and the commands above.
