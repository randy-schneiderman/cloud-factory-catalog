# azure/data-landing-zone

A place for incoming data: Data Lake Storage Gen2 with a `landing` and a `curated` container, and a
Synapse workspace whose serverless SQL endpoint queries them. Everything is reached from the company
network only. There is no dedicated SQL pool, so nothing is billed for compute while nobody queries.

| Setting | Meaning | Default |
|---|---|---|
| `name` | keeps two uses in one boundary apart | `data` |
| `archive_after_days` | move files in landing to the archive tier this many days after their last change, 30 to 3650 | 90 |
| `ingest_identities` | azure only: object IDs that read, write and delete files in landing | none |
| `transform_identities` | azure only: object IDs that read landing and write curated files | none |
| `reader_identities` | azure only: object IDs that read curated files | none |
| `sql_admin` | azure only: object ID that administers the SQL endpoint | none |
| `subnet` | azure only: subnet for the private endpoints | the network's first one |
| `private_dns_zones` | azure only: private DNS zones by name | none |

| Output | Meaning |
|---|---|
| `landing_storage` | `https://<account>.dfs.core.windows.net/landing` |
| `curated_storage` | `https://<account>.dfs.core.windows.net/curated` |
| `warehouse` | the serverless SQL endpoint, `<workspace>-ondemand.sql.azuresynapse.net` |

## What it builds

- One storage account from [`object-store`](../../modules/object-store/README.md): Data Lake Storage
  Gen2, no public access, no shared keys, deleted files and containers recoverable for 30 days,
  stored in one datacentre (`LRS`). Its containers are `landing`, `curated` and `workspace`, which
  holds only Synapse's own files. Only `landing` is moved to the archive tier.
- A Synapse workspace with its own managed network and data exfiltration protection, no public
  access, and sign-in with Entra ID only. No SQL administrator name or password is made or set.
- Private endpoints for the storage (`blob` and `dfs`) and for serverless SQL (`SqlOnDemand`), made
  by [`private-endpoint`](../../modules/private-endpoint/README.md).
- A storage rule that lets this one workspace reach the storage, which serverless SQL needs, since
  it cannot use the private endpoints.
- Roles, each on one container:

| Named in | `landing` | `curated` | `workspace` |
|---|---|---|---|
| `ingest_identities` | read, write, delete | | |
| `transform_identities` | read | read, write, delete | |
| `reader_identities` | | read | |
| the workspace's own identity | read | read | read, write, delete |

Read is `Storage Blob Data Reader`, write is `Storage Blob Data Contributor`: roles that the deploy
identity may grant. Azure has no role among them that only adds files, so whoever ingests can also
read and delete what is in `landing`.

It uses [`names`](../../modules/names/README.md) for the names.

## Before you use it

**The network.** The network team provides a subnet for the private endpoints, and these names must
resolve to them, from wherever data is loaded or queried:

| Zone | For |
|---|---|
| `privatelink.blob.core.windows.net` and `privatelink.dfs.core.windows.net` | the storage |
| `privatelink.sql.azuresynapse.net` | the SQL endpoint |

Give the zones' IDs in `private_dns_zones`, or let the company's own automation register the
endpoints. There is no endpoint for Synapse Studio, so use a SQL client such as `sqlcmd`.

The apply itself calls no data address of the storage or the workspace (seen against a stand-in).

**Who gets in.** All lists are empty by default, so nobody can load or query until someone is named.
An entry is an Entra **object ID** in lower case (for a managed identity, its principal ID; for an
app registration, the ID of its service principal, not the client ID). Another item's
`service_identity` output is such an ID: write it out, since an output can't be wired into a list.

- `ingest_identities` and `transform_identities` take managed identities and service principals.
  The role is granted as one to a service principal, so Azure should refuse a person or a group: no
  person gets write access.
- `reader_identities` also takes groups. Azure looks the type up, so a person's ID is accepted too;
  it gives read access only. A grant to an identity made moments before can fail: run again.
- An identity may be named in several lists, and twice in one. Two uses can name the same identity:
  each grants on its own containers, so removing it from one takes nothing away in the other.
- The deploy identity cannot be named: it may not grant itself roles.

**Who signs in to Synapse, and with what.** `sql_admin`, with an Entra token for
`https://database.windows.net/`. There is no password. Without `sql_admin`, Azure should leave the
identity that made the workspace, the pipeline's, as its administrator.

Name a managed identity, a service principal or a group of them. Azure does not check this, and
`sql_admin` can use the workspace's identity to read `landing` and `curated`, and let others do the
same. It cannot write through it.

## Loading and querying

1. An ingest identity uploads a file to `landing_storage`, with an Entra token, from the company
   network: `azcopy`, or an Azure storage SDK.
2. `sql_admin` connects to `warehouse`, database `master`, and once per container runs:

   ```sql
   CREATE CREDENTIAL [https://<account>.dfs.core.windows.net/landing] WITH IDENTITY = 'Managed Identity';
   ```

3. Then:

   ```sql
   SELECT TOP 10 *
   FROM OPENROWSET(BULK 'https://<account>.dfs.core.windows.net/landing/orders.csv',
                   FORMAT = 'CSV', PARSER_VERSION = '2.0', HEADER_ROW = TRUE) AS r;
   ```

4. To let someone else query, `sql_admin` runs:

   ```sql
   CREATE LOGIN [<name in Entra>] FROM EXTERNAL PROVIDER;
   GRANT ADMINISTER BULK OPERATIONS TO [<name in Entra>];
   GRANT REFERENCES ON CREDENTIAL::[https://<account>.dfs.core.windows.net/landing] TO [<name in Entra>];
   ```

Through SQL, the data containers can only be read. Transform identities write `curated` files to
storage directly.

## Who else can reach the data

- **The factory's `reader` role sees the resources and the activity log, never files or rows.**
- Anyone with a blob data role on the subscription: the team's deploy identity has one, and so has
  whoever the platform team grants one.
- An `Owner` or `Contributor` of the subscription can give themselves access.
- Nobody on the internet: neither the storage nor the workspace has public access.

## Getting data back

A deleted file or container can be restored for 30 days. **A file that is overwritten is probably
lost:** a data lake has no versions.

A file in the archive tier can't be read or queried until it has been moved back, which can take
hours. Deleting or moving it within 180 days of archiving is charged as 180.

## Changing it later

**Never change `name`.** It would mean new, empty resources; the plan stops at the workspace and
nothing changes.

| Setting | What a change does |
|---|---|
| `archive_after_days` | changes the rule in place. Files already archived stay there |
| `ingest_identities`, `transform_identities`, `reader_identities` | adds or removes that identity's roles |
| `sql_admin` | replaces the administrator. Logins and credentials stay |
| `subnet` | replaces the three private endpoints: unreachable for a short while, and new addresses |
| `private_dns_zones` | adding or removing a zone replaces that endpoint |

## Removing it

Ask the platform team first. The account's policies refuse to delete storage accounts and blob
containers. **Taking the item out of the app spec fails, and removes only the role grants:** the
named identities and the workspace lose their access to the files. The files, the workspace with
its logins and views, and the private endpoints stay. Put the item back and apply to restore the
grants.

To remove it on purpose, the platform team lifts the policies, as
[account's README](../../solutions/account/README.md#deleting-what-holds-data) says: the storage
account needs both exemptions, and the containers `landing`, `curated` and `workspace` the one from
`factory-keep-inside`. Then take the item out and run the pipeline. That deletes the data, and the
workspace with every SQL object in it. A deleted storage account may be recoverable for 14 days;
do not count on it.

## Not proven live

The tests use a simulated provider. The real provider was also run against a local stand-in for
Azure, with no call to Azure: the apply, a second plan with no change, a new `archive_after_days`
and reader, a removal that the stand-in refused at the containers, and putting it back. From
Microsoft's documentation, web search excerpts or memory only:

- **That serverless SQL reaches the storage at all** with public access off, through the rule for
  the workspace. Microsoft's documentation describes such rules, and says they stay in force when
  public access is disabled, but not this combination. Microsoft has also announced that Synapse
  will stop reaching storage as a trusted service; whether that affects this rule is not known. If
  queries fail with "cannot be opened", this is the first suspect. Files can still be loaded and
  read through the private endpoints.
- That Synapse's managed resource group passes the `required_tags` guardrail. Synapse makes it, and
  whether it copies the workspace's tags is unknown.
- That Azure accepts a workspace with no SQL administrator name or password, and who becomes its
  administrator without `sql_admin`.
- The SQL statements above, and that `CREATE LOGIN` works when `sql_admin` is a service principal:
  Azure may want the workspace's identity to have the Entra role `Directory Readers` for it.
- That Azure refuses a person or group where the grant says service principal.
- That a role on a container is enough for `azcopy` and the storage SDKs.
- That the deploy identity's rights are enough for all of it.
- The times for getting data back.
