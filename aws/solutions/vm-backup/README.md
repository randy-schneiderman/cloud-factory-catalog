# vm-backup

A private Ubuntu 24.04 LTS virtual machine on the company network, with two ways back: disk snapshots for a
quick restore and daily backups in an AWS Backup vault. You sign in through Session Manager: there is
no SSH key and no inbound rule.

| Setting | Meaning | Default |
|---|---|---|
| `name` | keeps two uses in one boundary apart. [Never change it](#changing-it-later) | `vm` |
| `size` | `small` (`t3.small`), `medium` (`m7i.large`) or `large` (`m7i.xlarge`) | `small` |
| `disk_gb` | size of the disk, 20 to 1024. It can grow, never shrink | `50` |
| `backup_days` | how long each daily backup is kept, 7 to 365 | `30` |
| `snapshot_days` | how long each daily disk snapshot is kept, 1 to 5 | `2` |
| `cloud_init` | script (`#!`) or `#cloud-config` that [sets the machine up](#setting-the-machine-up) when it is first made | none |

| Output | Meaning |
|---|---|
| `instance_id` | ID of the VM |
| `private_ip` | its address in the company's network |
| `instance_identity` | ARN of the role the VM runs as |

## What it builds

- A VM with Ubuntu 24.04 LTS, the newest image Canonical lists when it is made, in the first of the
  network's subnets. No public address, IMDSv2 only, and termination protection. A newer image does
  not replace it, so **patching the system is yours**. The instance metadata answers only the machine
  itself (hop limit 1): a container on a bridge network does not get the role's credentials.
- A disk of its own (`gp3`), encrypted with the account's default EBS key.
- A security group with no inbound rule. Everything may go out.
- Its own role, which allows Session Manager (`AmazonSSMManagedInstanceCore`) and nothing else. That
  AWS policy would also let the machine read every Parameter Store parameter, so the role denies
  reading this account's own. AWS's public parameters stay readable.
- A daily snapshot policy (Data Lifecycle Manager), a backup vault with its lock, a daily backup plan,
  and a role for each. All roles carry the permissions boundary.

The snapshot policy and the backup plan find the VM by its tag `vm-backup`. Another
instance with the same tag and value is copied too.

## Before you use it

- **Your network must let the VM reach Systems Manager**, or nobody can sign in. In a private subnet
  that means VPC endpoints for `ssm`, `ssmmessages` and `ec2messages`, with private DNS, that accept
  HTTPS from the subnet, or another route to those services.
- **Nobody can sign in yet.** The factory gives people read access only. The platform team grants
  `ssm:StartSession` on this VM to those who need it. Then, with the Session Manager plugin:
  `aws ssm start-session --target <instance_id>`. **A session can become root with `sudo`**, and so use
  the VM's role: grant it to those who may have both.
- System updates and package installs need a way to Ubuntu's mirrors or to a mirror or proxy of the
  company's. This item cannot give one.
- No logging or monitoring agent is added.
- **Ask for one trial restore after the first backup.** A restore that has never been tried may fail
  when you need it. Someone with `backup:StartRestoreJob` and `iam:PassRole` on the `_backup` role
  restores [the backup](#from-a-backup) into the network's shared subnet, with this VM's security
  group and its original instance role, signs in to the copy, and deletes it.

## Setting the machine up

`cloud_init` is the VM's user data. cloud-init runs it **once, at the first start**, as root. Later
changes to the setting do nothing, not even a restart.

- **No secrets, in the script or in what it prints.** Auditors can read user data, and readers the
  console output, where a script's output goes. Every program on the machine can read the script, and
  it is in the plan's output and the Terraform state.
- What it can install depends on what the company's network lets the machine reach.
- A script that fails does not fail the pipeline run. `aws ec2 get-console-output --instance-id
  <instance_id> --latest --output text` shows it, and `/var/log/cloud-init-output.log` on the
  machine.
- EC2 takes at most 16 KB. The setting's 12000 characters fit unless many are not ASCII.

## Snapshots and backups

| | Snapshots | Backups |
|---|---|---|
| For | undoing a mistake of the last days: a bad upgrade, a deleted file | losing the VM or its disk, or someone deleting things |
| Holds | the disks | the VM: an image of it with its disks. Not its user data |
| Taken | daily, from 22:00 UTC | daily, from 00:00 UTC |
| Kept | `snapshot_days` | `backup_days` |
| Where | beside the disk, as EBS snapshots | in the backup vault |
| Who can delete them | anyone who may delete snapshots, the pipeline's role included | [nobody while the vault is locked](#what-protects-the-backups) |

Neither is taken before the first night. Both are crash-consistent: what a program held only in
memory is not in them.

### Check that they run

**AWS tells nobody when a backup or a snapshot fails.** After the first night, the platform team
checks for one of each:

```sh
aws backup list-recovery-points-by-backup-vault --backup-vault-name <vault>
aws ec2 describe-snapshots --owner-ids self --filters Name=tag:Name,Values=<name of the VM>
```

If there is no recovery point, `aws backup list-backup-jobs --by-backup-vault-name <vault>` says why.
The vault has the VM's name, cut shorter when that is long. To be told from then on, the platform
team sends these EventBridge events somewhere people read, such as an SNS topic. This item makes no
alert.

| Source | Detail type | Which |
|---|---|---|
| `aws.backup` | `Backup Job State Change` | state `FAILED`, `ABORTED` or `EXPIRED` |
| `aws.dlm` | `DLM Policy State Change` | the snapshot policy went into error |
| `aws.ec2` | `EBS Multi-Volume Snapshots Completion Status` | result `failed` |

AWS Backup can also notify an SNS topic from the vault (`aws backup put-backup-vault-notifications`).
A plan that selects nothing starts no job and sends no event, so the first check is still needed.

## Restoring

The platform team does this by hand: people in your team have read access only. **Restore beside the
VM and copy the data back.** Do not swap the VM's disk for another.

### From a snapshot

```sh
aws ec2 describe-snapshots --owner-ids self --filters Name=tag:Name,Values=<name of the VM>
aws ec2 create-volume --snapshot-id <snapshot> --availability-zone <the VM's zone> --volume-type gp3
aws ec2 attach-volume --volume-id <volume> --instance-id <instance_id> --device /dev/sdf
# on the VM; lsblk shows which device is new
sudo mount -o ro /dev/nvme1n1p1 /mnt
```

Copy what you need, `umount`, then `aws ec2 detach-volume` and `delete-volume`. **Detach it before
the VM is restarted:** it is a copy of the system disk and the VM may start from the wrong one.

### From a backup

In AWS Backup, open the vault, choose a recovery point of this VM and restore it:

- **IAM role for the restore:** the role this item made for backups, the one the backup plan's
  resource assignment names (`..._backup` through the naming pattern). It may restore, and may pass
  the VM's own role to the new machine, so choose to keep the original instance role. The permissions
  boundary does not stop this.
- The network's shared private subnet, this VM's security group, no public address.
- In the restore's settings turn termination protection off, or turn it off before you delete the
  copy.

Whoever starts the restore needs `backup:StartRestoreJob` and `iam:PassRole` on that role. From the
command line: `aws backup get-recovery-point-restore-metadata`, edit, then
`aws backup start-restore-job --iam-role-arn <that role> --resource-type EC2`.

The copy is a new machine that the factory does not manage. If it carries the tag `vm-backup`, remove
the tag, or it is snapshotted and backed up too. Terminate it when you are done.

- **It holds what `cloud_init` installed**, since that is on the disk. AWS says a restore does not
  bring the user data back, so the script should not run again there. That is not proven, so write a
  script that is safe to run on a disk that already holds data.
- **It starts the same services with the same role.** A job runner, a queue consumer or a scheduled
  task then works twice, on the same data. Stop what must not, or restore where it cannot reach it.

## What protects the backups

- **The vault's lock**, in governance mode: a backup cannot be deleted before it expires while the
  lock is on. Someone with the right to do so can take the lock off, the pipeline's role included. It
  stops a mistake, not a determined administrator. Compliance mode, which nobody can undo, is not used.
- **AWS refuses to delete a vault that holds backups.**
- **Termination protection** on the VM stops a removal before anything else happens
  ([below](#removing-it)).

## Changing it later

**Never change `name`.** A new name means new, empty resources. The plan is refused at the vault and
nothing changes.

| Setting | What a change does |
|---|---|
| `size` | stops the VM, changes it and starts it again. `private_ip` stays |
| `disk_gb` | a larger disk grows while the VM runs; the file system takes up the space at the next restart. A smaller one passes the plan and fails when applied |
| `backup_days` | changes the daily rule, for backups taken from then on |
| `snapshot_days` | changes the schedule. Nothing restarts |
| `cloud_init` | nothing |

A newer Ubuntu image and a changed order of the network's subnets change nothing. A change that would
replace the VM is refused at plan time. **Moving the boundary's network to another VPC is not
supported:** the VM stays in its subnet.

## Removing it

Ask the platform team first.

**Taking the item out of the app spec by mistake removes nothing.** The run tries the VM first, is
refused by its termination protection, and stops. The VM, its backups and its snapshots go on as
before. The run fails until you put the item back.

This holds only while termination protection is on. To remove it on purpose:

1. Turn the protection off:
   `aws ec2 modify-instance-attribute --instance-id <instance_id> --no-disable-api-termination`.
2. Take the item out and run the pipeline. The VM and its disk, the backup plan, the snapshot policy
   and the vault's lock go. **Backups and snapshots stop here.** If the vault holds backups the run
   then fails at the vault. The vault, the backup role and the VM's role stay.
   **Every pipeline run of this app then fails until the vault is empty**, which takes up to
   `backup_days`. To go on deploying, delete the backups by hand: this run has removed the lock.
3. Wait until the last backup expires, `backup_days` after it was taken, or delete the backups by hand
   (`aws backup list-recovery-points-by-backup-vault`, `delete-recovery-point`). Then run the pipeline
   again, and the rest goes. Keep the backup role until then: AWS Backup expires backups with it.
4. **Delete the snapshots by hand.** Once the snapshot policy is gone, nothing expires them.

## Not proven live

The tests use a simulated provider. The real provider was also run against a local stand-in for AWS,
with no call to AWS: creating it, a second plan without changes, which settings update in place, the
refused rename, the removal by mistake and on purpose. What AWS itself does is known from its
documentation, web search results or memory only:

- That the refusals happen: termination protection, the vault with backups, the vault lock in
  governance mode, a smaller disk.
- That naming `arn:aws:ec2:*:*:instance/*` backs instances up where EC2 is switched off in the
  region's AWS Backup service settings, and that the condition narrows it to this VM. Check for a
  recovery point after the first night.
- That the event names above are as written.
- That the two AWS backup policies and `iam:PassRole` are enough to back up and restore, and that AWS
  Backup deletes expired backups with the role that made them. No restore has been run.
- That the snapshot role's AWS policy is enough, and that a new role is ready by the time the backup
  selection and the snapshot policy use it. If a first run fails there, run it again.
- That Session Manager works with the account's parameters denied.
- The image's parameter name, the Session Manager setup, and the restore commands.
