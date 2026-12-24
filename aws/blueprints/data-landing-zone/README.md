# aws/data-landing-zone

A place for incoming data: a landing bucket, a curated bucket, Glue databases for the tables and
Athena to query them, for the IAM roles you name.

| Setting | Meaning | Default |
|---|---|---|
| `name` | keeps two uses in one boundary apart | `data` |
| `archive_after_days` | move files in landing to S3 Glacier Instant Retrieval this many days after they are written, 30 to 3650 | 90 |
| `ingest_identities` | aws only: ARNs of IAM roles that add files to landing | none |
| `transform_identities` | aws only: ARNs of IAM roles that read landing, write curated files and tables and run queries | none |
| `reader_identities` | aws only: ARNs of IAM roles that read curated files and tables and run queries | none |
| `query_limit_gb` | aws only: gigabytes one query may scan before it is stopped, 1 to 100000 | 100 |

| Output | Meaning |
|---|---|
| `landing_storage` | name of the landing bucket |
| `curated_storage` | name of the curated bucket |
| `warehouse` | name of the Athena workgroup readers use. Transforms use `<warehouse>.transform` |

## What it builds

- Three buckets from [`object-store`](../../modules/object-store/README.md): landing, curated and
  query results. Private, versioned, encrypted with S3's keys. Only landing moves files to the
  archive class. Query results are deleted after 30 days, and kept 30 more as old versions.
- Two Glue databases: `<warehouse>_landing`, in the landing bucket, and `<warehouse>_curated`, in the
  curated bucket, with `<warehouse>` in lower case and `-` and `.` written as `_`.
- Two Athena workgroups. Both enforce their settings, encrypt results in their own folder of the
  results bucket and stop a query at `query_limit_gb`.
- One IAM policy for each of the three lists, attached to each role the list names.
- A lock: an empty CloudWatch log group, `<warehouse>.lock`, with deletion protection.

[`names`](../../modules/names/README.md) makes the names.

| Named in | Landing bucket | Curated bucket | Tables | Athena |
|---|---|---|---|---|
| `ingest_identities` | adds files | nothing | nothing | nothing |
| `transform_identities` | reads | reads, writes, deletes | creates and changes them in both databases | `<warehouse>.transform` |
| `reader_identities` | nothing | reads | reads those of the curated database | `<warehouse>` |

**Why two workgroups.** Whoever may use a workgroup can fetch the results of every query run in it.
A transform's queries read landing data, so readers have no right to its workgroup or its results,
and list only their own folder of the results bucket. They can still list the names of uploads that
are unfinished anywhere in it: S3 can't limit that to a folder.

## Why the roles get a policy

The item attaches its own policy to roles it does not own, since AWS offers no other way that lasts:

- A bucket has one policy, which `object-store` owns, and an account has one Glue resource policy
  for each region: a second use, or another item, would overwrite it. Athena workgroups have none.
- Each use has its own policies and attachments, so a second use changes nothing of the first. An
  update of the item that made a role leaves them alone, and one removed from a list is detached and
  nothing else.
- The policy's size does not grow with the list.

Inside one account a role's policy is enough to reach a bucket. The role's permissions boundary must
allow it too: `factory-permissions-boundary` allows everything but what protects the factory.

## Naming who may use it

**All three lists are empty by default, so nobody can load or query until someone is named.**

- **In 0.1.0 only workload roles can be named and can query, no person.** People's sign-in roles
  have a path and are refused, and the factory's read access is denied files and query results.
- Each entry is `arn:aws:iam::<this boundary's account>:role/<name>`. Another item's
  `service_identity`, `instance_identity` or `workload_identity` output has this form; an output
  can't be wired into a list, so write it out.
- Refused: users, groups, wildcards, other accounts, roles with a path (so the company's own roles
  under `company/`, and AWS's own, people's sign-in roles included) and names starting with
  `factory`.
- A role must exist when it is named, and carry the permissions boundary
  `factory-permissions-boundary`, as every role the pipeline makes does. The boundary stops the
  pipeline from attaching a policy to any other role.
- AWS allows ten attached policies on a role by default. One use adds up to three
  for a role named in all lists.

## Before you use it

- **Make tables with a location in the curated bucket**, then `INSERT INTO`. Either
  `CREATE EXTERNAL TABLE ... LOCATION 's3://<curated>/...'`, or an Iceberg table:
  `CREATE TABLE ... (...) LOCATION 's3://<curated>/...' TBLPROPERTIES ('table_type'='ICEBERG')`.
- **A plain `CREATE TABLE AS SELECT` fails.** These workgroups refuse a location of its own for it, so its
  files would go to the query results and be deleted after 30 days, unreadable to readers. The transform
  policy denies writing there, in both workgroups. Don't run one in the workgroup of another landing zone
  that a role can also read: nothing refuses it there.
- A query that reaches `query_limit_gb` is stopped, and Athena still charges for what it scanned.
- Files in landing that moved to Glacier Instant Retrieval can still be queried at once, but reading
  them costs more, and one deleted or replaced within 90 days of the move is charged for the 90.
  Objects under 128 KB do not move.
- A role that only ingests can upload and nothing more: it can't list or read, so `aws s3 sync` and
  checks for whether a file exists fail. Use plain uploads. One under a name that exists replaces
  the file, and the old version is kept for 30 days.

## Who else can reach the data

- **The people the factory gives read access can't read files or query results.** `account` denies
  it to them, and partition values and column statistics from Glue too. They see buckets, database
  and table definitions, query IDs and the names of files. A partition's values are usually part of
  its files' names, so put no personal data in a partition key or a file name.
- The pipeline's deploy role is an administrator of the account and reaches all of it, as does
  whoever the platform team grants such rights. A role with rights on all of S3 or Glue does too.
- With the company's Lake Formation defaults unchanged, as in a new account, IAM alone decides who
  may use the tables. If they were changed so that new databases are governed by Lake Formation, the
  roles here can't use the tables until a Lake Formation administrator grants them.
- Nothing is public. Reading needs sign-in, but neither S3 nor Athena is limited to the company
  network.

## Changing it later

**Never change `name`.** It would mean new, empty resources; the plan is refused and nothing changes.

| Setting | What a change does |
|---|---|
| `archive_after_days` | changes the landing bucket's rule in place. Files already moved stay in the archive class |
| the three lists | attaches or detaches the policy of that list; other roles keep theirs |
| `query_limit_gb` | changes both workgroups in place |

**Two uses may name the same role.** Each attaches its own policies, so taking the role out of one
use's lists, or removing that use, takes only what that use granted: the role keeps what the other
grants.

**Before a role named here is removed or replaced** (for example by taking out the item that made
it), take it out of the lists and run the pipeline. AWS does not delete a role with a policy
attached, so such a run fails. It may already have removed that item's other rights from the role:
take the role out of the lists here and run again.

## Removing it

**Taking the item out of the app spec does not finish.** The run stops at the lock, which AWS
refuses to delete, before anything else is destroyed. Put the item back and apply; nothing changes.

To remove it on purpose, ask the platform team. The tables are deleted with their databases.

1. Stop what writes to it, and copy out the data and table definitions you need.
2. Empty the three buckets, **old versions and delete markers included**. In the console: the bucket,
   then "Empty".
3. Switch the lock's protection off:

   ```sh
   aws logs put-log-group-deletion-protection --region <region> \
     --log-group-identifier <warehouse>.lock --no-deletion-protection-enabled
   ```

4. Take the item out and run the pipeline. No other run may come between: while the item is in the
   spec, a run switches the protection on again.

If a bucket still holds something at step 4, the run fails there, with the grants, databases and
workgroups already gone. That bucket has lost its versioning, lifecycle rules and HTTPS rule; its
public access block stays. Empty it and run again.

## Not proven live

The tests use a simulated provider. The real provider was also run against a local stand-in for
AWS, with no call to AWS: the apply and a second plan with no change, taking the item out, a new
`name`, a role taken out of a list, two uses naming the same role and one dropping it, and the removal steps with a bucket still holding files. The
stand-in answers as we think AWS does. From AWS documentation or from memory only:

- That CloudWatch Logs refuses to delete a protected log group, and the command above.
- That these actions are enough for Athena, with its console, drivers and Iceberg tables, to load and
  query, and that Athena needs `glue:GetDatabase` on the database named `default`.
- Where a `CREATE TABLE AS SELECT` puts its files in a workgroup that enforces its settings, so that
  the denial stops it, and that it stops nothing else Athena writes.
- The Iceberg statement above.
- That Athena lists nothing in the results bucket outside the readers' own folder for a reader.
- What Lake Formation's defaults allow, the quota of policies on a role, and that AWS does not delete
  a role with a policy attached.
- A role or policy made just before may not be seen for a moment. Run the pipeline again.
- The archive class's minimum charge and size limit.
