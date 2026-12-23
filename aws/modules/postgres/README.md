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
- `user` is the server's master user. For an app with fewer rights, make a further user in the database.
- The only way in is port 5432 from `client_security_group_id`. There is no public address.
- It needs subnets in two zones, also without a standby, or the plan stops. The security group is made
  here, since AWS does not let an account use one of the network's owner.
- The identifier is lower case, at most 63 characters, and has no two hyphens in a row: a name that had
  gets a hash.
- Storage is encrypted with the account's own RDS key, starts at 20 GB and grows to 200 GB.
- A changed `size` or `high_availability` waits for the next maintenance window. Minor versions are
  installed there too; a new major version needs a new version of this module.

## Removing it

The plan shows the deletion, but the run then fails: the server has deletion protection. People have no
write access, so the platform team does the first step, as `FactoryAdmin`.

1. Switch the protection off, outside Terraform:

   ```sh
   aws rds modify-db-instance --region <region> --db-instance-identifier <identifier> \
     --no-deletion-protection --apply-immediately
   ```

2. Take the use out of the app spec and run the pipeline. No other run may come between: while the use is
   in the spec, a run switches the protection on again.

Terraform reads the switched-off protection, then deletes the server. That makes a last snapshot,
`<identifier>-final`, and keeps the automatic backups until they expire. If a snapshot of that name is
left from an earlier server, the deletion fails: copy it to another name and delete it first.

**Do not delete the server by hand.** Plans keep working, but while the use is in the spec the next run
makes a new, empty server in its place. No last snapshot is made then unless you ask for one.

These steps were tried with the real provider, for the server alone, against a stand-in for RDS, not
against AWS.

**Nothing here is proven live.** That RDS refuses connections without TLS by default since PostgreSQL 15,
and what the secret holds, is from memory of its documentation. That PostgreSQL 18 does not run on these
sizes yet is from a third party's copy of AWS's table.
