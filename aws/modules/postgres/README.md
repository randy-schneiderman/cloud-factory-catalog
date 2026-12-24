# postgres

A PostgreSQL 17 server on RDS, private and encrypted, in the company's network.

| Input | Meaning |
|---|---|
| `context` | as the factory passes it. `network` must be set |
| `name` | name of the server within the boundary |
| `size` | `small` `db.t4g.small`, `medium` `db.m7g.large`, `large` `db.m7g.xlarge` |
| `backup_days` | days that daily backups are kept, 1 to 35 |
| `high_availability` | keep a standby in another zone |
| `client_security_group_id` | the one security group that may connect |

Outputs: `host`, `database`, `user`, `secret_arn`. The port is 5432.

- **The password is never in Terraform.** RDS makes it and keeps it in Secrets Manager, as JSON with
  `username` and `password`. It is changed every 7 days, so an app must read it again when signing in
  fails.
- `user` is the server's master user, so the app may do everything in the database. Version 0.1.0 offers no
  further user with fewer rights.
- The only way in is port 5432 from `client_security_group_id`. There is no public address.
- It needs subnets in two zones, also without a standby, or the plan stops. The security group is made
  here, since AWS does not let an account use one of the network's owner.
- The identifier is lower case, at most 63 characters, and has no two hyphens in a row: a name that had
  gets a hash.
- Storage is encrypted with the account's own RDS key, starts at 20 GB and grows to 200 GB.
- A changed `size` or `high_availability` waits for the next maintenance window. Minor versions are
  installed there too; a new major version needs a new version of this module.

## The database's log

**A failed query's statement is not in the log**, nor the details, hints and context of its error: the
server's parameters `log_min_error_statement = panic` and `log_error_verbosity = terse` leave them out. The
driver returns the whole error to the app. The first line of an error is still logged and can quote a bad
value, such as `invalid input syntax for type integer: "..."`. So use bound parameters, and do not put
private data in names of tables or columns.

RDS keeps the log on the server, for 3 days unless changed; this module does not send it to CloudWatch
Logs. Whoever may download it can read it: people with the account's `reader` role, the platform team, and
probably an `auditor`. The app's own role may not.

The server is made with these parameters. A server that already runs and is only then given them uses them
after a restart by hand; no maintenance window restarts it for that. The group is named for the server's
major version, so that a later version of this module can make the next group before the server leaves this
one. No major upgrade has been tried.

The restart is from a search excerpt of RDS's documentation, the 3 days from another. What AWS's policies for
the roles allow is from memory.

## Removing it

The server has deletion protection, and no setting turns it off. People have no write access, so the
platform team does the first step, as `FactoryAdmin`. **Keep this order:**

1. **Platform:** switch the protection off, outside Terraform. No run of the app may come between this and
   step 2: while the use is in the spec, a run switches the protection on again.

   ```sh
   aws rds modify-db-instance --region <region> --db-instance-identifier <identifier> \
     --no-deletion-protection --apply-immediately
   ```

2. **Team:** take the use out of the app spec and run the pipeline. It deletes what uses the database, then
   the server. That makes a last snapshot, `<identifier>-final`, with everything the app wrote.
3. **Platform:** check that the snapshot is there. It stays until someone deletes it, and the automatic
   backups until they expire.

   ```sh
   aws rds describe-db-snapshots --region <region> --db-snapshot-identifier <identifier>-final
   ```

**Without step 1 the app goes down.** The run deletes the app and its load balancer first and then fails
at the server: `Cannot delete protected DB Instance`. The data is safe. Then either

- go on: do step 1 now and run the pipeline again, or
- go back: put the use back and run the pipeline. The app is made again, **with a new load balancer that
  has another name**: callers of that name, and the DNS record of a `hostname`, must change.

**After a first start that failed half-way,** AWS may have made the server although the run failed. The next
run then wants to replace it, and the deletion protection refuses that: the platform team does step 1, and
the pipeline runs again. Not tried on AWS.

If a snapshot of that name is left from an earlier server, the deletion fails, also after the app has gone:
before step 1, copy the old one to another name and delete it.

**Do not delete the server by hand.** Plans keep working, but while the use is in the spec the next run
makes a new, empty server in its place. No last snapshot is made then unless you ask for one.

The order, both ways out of a run without step 1, and a run that comes between were tried with the real
provider against a stand-in for AWS, with a listener in the place of the app. The `aws` commands
themselves were not run.

**Nothing here is proven live.** That RDS refuses connections without TLS by default since PostgreSQL 15,
and what the secret holds, is from memory of its documentation. That PostgreSQL 18 does not run on these
sizes yet is from a third party's copy of AWS's table.
