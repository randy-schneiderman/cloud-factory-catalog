# gcp/vm-backup

A private Linux virtual machine on the company network, with two ways back: disk snapshots for a
quick restore and daily backups in a Backup and DR vault.

| Setting | Meaning | Default |
|---|---|---|
| `name` | keeps two uses in one boundary apart | `vm` |
| `size` | `small` (`e2-small`), `medium` (`e2-standard-2`) or `large` (`e2-standard-4`) | `small` |
| `disk_gb` | size of the disk, 20 to 1024. It can grow, never shrink | 50 |
| `backup_days` | how long each daily backup is kept, 7 to 365 | 30 |
| `snapshot_days` | how long each daily disk snapshot is kept, 1 to 5 | 2 |
| `cloud_init` | a script or cloud-config that sets the machine up when it is first made | none |
| `subnet` | gcp only: name of the subnet to use | the first in the boundary's region |

| Output | Meaning |
|---|---|
| `instance_id` | the VM, as `projects/<project>/zones/<zone>/instances/<name>` |
| `private_ip` | its internal address. It is not reserved: a VM made anew may get another |
| `instance_identity` | email of the service account the VM runs as |

## What it builds

- A VM from the Ubuntu 24.04 LTS image family, in zone `<region>-b`, with no external address,
  Shielded VM (secure boot, vTPM, integrity monitoring) and deletion protection.
- Sign-in by OS Login only. SSH keys set on the project do not work.
- A disk of its own (`pd-balanced`). A newer image in the family does not replace it, so **patching
  the system is yours**.
- Its own service account, through [`workload-identity`](../../modules/workload-identity/README.md),
  with `roles/logging.logWriter` and `roles/monitoring.metricWriter` and no other role. Its token is
  for every API (`cloud-platform`), so those roles are the whole limit.
- A snapshot schedule on the disk, and a backup vault, a daily backup plan and the link from the
  plan to the VM. All in the boundary's region.

## Before you use it

Right after the first apply, once per use of this item (each has its own vault).

**1. Let the vault restore.** It takes backups without any grant, but restoring needs two, for the
vault's own service agent. Read its address:

```sh
gcloud backup-dr backup-vaults describe VAULT --location=REGION --project=PROJECT \
  --format='value(serviceAccount)'
```

The platform team grants it, on the project:

```sh
gcloud projects add-iam-policy-binding PROJECT \
  --member=serviceAccount:AGENT --role=roles/backupdr.computeEngineOperator
```

The network team grants it, on the subnet in the host project:

```sh
gcloud compute networks subnets add-iam-policy-binding SUBNET --region=REGION --project=HOST_PROJECT \
  --member=serviceAccount:AGENT --role=roles/compute.networkUser
```

Then, after the first backup, [try one restore](#from-a-backup). The factory makes neither grant.
`VAULT` and `VM` have the same name, from your naming pattern.

**2. Let people in, if they need to.** Nobody in the team can sign in: the factory gives people read
access only, and the deploy identity cannot grant sign-in. The platform team grants, on **this VM**
and its service account, not on the project: `roles/compute.osLogin` or `roles/compute.osAdminLogin`
on the VM, `roles/iam.serviceAccountUser` on the VM's service account and, to come through
Identity-Aware Proxy, `roles/iap.tunnelResourceAccessor` for this VM. The network team must also
allow SSH in the host project, for example from Identity-Aware Proxy's range `35.235.240.0/20`.
This item makes no firewall rule.

## Who can see what

**The people the factory gives read access can read the project's logs, but not the data.**
Here the data is what is on the disk, in its snapshots and in its backups. They do see the VM's
settings, `cloud_init` included. The project's owners, the deploy identity and whoever of the platform
team holds a role over disks or backups can get at the data.

## Setting the machine up

`cloud_init` is a script, starting with `#!`, or a cloud-config, starting with the line
`#cloud-config`, of at most 12000 characters. It is the VM's `user-data`, which cloud-init on
Google's Ubuntu images runs **once per VM**. It may run again on a VM restored from a backup, which
is a new VM with a disk that already holds your data: **write it so that it is safe to run there**,
for example never formatting or overwriting what it finds. Changing or removing it later does
nothing, and neither does adding it to a VM made without it. A new script needs a new use.

- **No secrets in it.** Whoever can see the VM can read it, the team's readers included.
- What it can download is for the company's network to decide. With no external address the VM
  reaches the internet, and the system's package mirrors, only through a Cloud NAT, a mirror or
  another way out that the network has.
- Read its log on the VM, in `/var/log/cloud-init-output.log`, or in the serial port's output:
  `gcloud compute instances get-serial-port-output VM --zone=ZONE --project=PROJECT`.

Without it nothing is installed: no logging or monitoring agent either. Install the Ops Agent to use
the VM's two roles. Metadata set on the VM by hand is removed by the next pipeline run, except
`user-data`.

## Snapshots and backups

| | Snapshots | Backups |
|---|---|---|
| For | undoing a mistake of the last days: a bad upgrade, a deleted file | losing the VM or its disk, or someone deleting things |
| Holds | the disk | the VM: its disk and its configuration |
| Taken | daily, from 22:00 UTC | daily, between 00:00 and 06:00 UTC |
| Kept | `snapshot_days` | `backup_days` |
| Where | beside the disk, in the project | in a backup vault |
| Who can delete them | anyone who may delete snapshots, the pipeline included | nobody for the first 7 days; then whoever may delete backups, the pipeline included |

Neither is taken before the first night. Both are crash-consistent: what a program held only in
memory is not in them.

Restoring is done by the platform team, by hand: people in the team have no right to. **Restore
beside the VM and copy the data back.** Do not swap the VM's disk: the next pipeline run would try
to make the VM anew.

### From a snapshot

```sh
gcloud compute snapshots list --filter="sourceDisk~/disks/VM$" --project=PROJECT
gcloud compute disks create VM-restore --source-snapshot=SNAPSHOT --zone=ZONE --project=PROJECT
gcloud compute instances attach-disk VM --disk=VM-restore --device-name=restore \
  --zone=ZONE --project=PROJECT
# on the VM
sudo mount -o ro /dev/disk/by-id/google-restore-part1 /mnt
```

Copy what you need, unmount, then `detach-disk` and `disks delete` it. **Detach it before the VM is
restarted:** it is a copy of the system disk, with the same labels. A pipeline run detaches it too.

### From a backup

**Before you restore:** if the VM was made with `cloud_init`, the script may run again on the
restored VM and change the very data you want back. Unless you know it is safe, leave it out: the
console's steps below are then not enough, so restore with `gcloud backup-dr backups restore compute`
and add an empty cloud-config in place of the script:

```sh
--metadata='user-data=#cloud-config,enable-oslogin=TRUE,block-project-ssh-keys=TRUE'
```

The other two keys keep sign-in as this item sets it, in case the flag replaces all the metadata.

In the trial restore, look in the restored VM's `/var/log/cloud-init-output.log` for whether the
script ran again.

In the console, open Backup and DR, then the vault's backups, choose the backup of this VM and
restore it as a **new** VM, with another name, in the same project and region. Copy the data back,
then delete that VM. It is not managed by the factory, so nothing protects or backs it up.

Whoever restores needs `roles/backupdr.restoreUser` and the right to create VMs, and the vault's
agent needs [both grants](#before-you-use-it).

## What the vault holds back

`backup_days` is the retention of the daily rule. The vault's **minimum enforced retention** is
another thing: how long a backup cannot be deleted by anyone. It is 7 days here, whatever
`backup_days` is, so that removing the item never waits longer than that. The vault is not locked,
so someone with the rights can change the period; backups already taken keep theirs. A new
`backup_days` applies to backups taken from then on.

## Changing it later

**Never change `name`.** It would mean new, empty resources; the plan stops at the disk.

| Setting | What a change does |
|---|---|
| `size` | stops the VM, changes it and starts it again |
| `subnet` | stops the VM, moves it and starts it again. `private_ip` changes |
| `disk_gb` | a larger disk grows while the VM runs; the system takes up the space at its next start. A smaller one is refused at plan time |
| `backup_days` | changes the daily rule, for backups taken from then on |
| `snapshot_days` | changes the schedule. Nothing restarts |
| `cloud_init` | nothing: it runs only when the VM is first made |

A change that would replace the disk is refused at plan time and changes nothing.

## Removing it

Ask the platform team first.

Taking the item out of the app spec and running the pipeline **changes nothing**: the run is refused
at the link from the backup plan to the VM (`cannot destroy BackupDRBackupPlanAssociation`), and
daily backups go on. If that was a mistake, put the
item back.

To remove it on purpose, with the item taken out of the app spec:

1. The platform team deletes the link, which **stops the daily backups**, and turns off the VM's
   deletion protection. The link has the VM's name.

   ```sh
   gcloud backup-dr backup-plan-associations delete VM --location=REGION --workload-project=PROJECT
   gcloud compute instances update VM --no-deletion-protection --zone=ZONE --project=PROJECT
   ```

2. Run the pipeline. Everything goes but the vault: the VM, its disk, the plan, the schedule and the
   service account. The run ends in an error at the vault, and **every pipeline run of this app
   fails until the vault is gone**, which can be `backup_days` from now.
3. Wait until the last backup expires, `backup_days` after it was taken, or delete the backups by
   hand once each is 7 days old.
4. An empty vault is still refused, because it keeps a record of the VM it backed up (its data
   source). The platform team deletes it:

   ```sh
   gcloud backup-dr backup-vaults delete VAULT --location=REGION --project=PROJECT \
     --ignore-inactive-datasources
   ```

5. Run the pipeline again. It succeeds.

The snapshots expire after `snapshot_days`, though the last one may stay: delete it by hand. While a
vault holds backups under enforced retention, Google also puts a lien on the project, so the project
cannot be deleted.

## Not proven live

The tests use a simulated provider. The real provider was also run against a local stand-in for
Google's APIs, with no call to Google: the apply, what a changed setting updates or replaces, the
order of removing the item, and that a run detaches a disk attached by hand. The `gcloud` commands to
delete the link and the vault were run against the stand-in too. What Google itself does is known
from its documentation or from memory only:

- That the vault's service agent needs no role to **take** backups of a VM in its own project, that
  the two grants above are enough to restore, and that the deploy identity's roles are enough to make the vault, the plan, the link and the schedule.
- That the link may fail right after a new vault, before its service agent is ready. If it does,
  run the pipeline again.
- That every region has a zone `b` with these machine types, and the image family's name.
- That Google takes this backup window, and a `backup_days` equal to the vault's 7 days.
- That Google takes a retention of up to 365 days with this vault and plan.
- The vault's refusal to be deleted while it holds backups or a data source, and that
  `--ignore-inactive-datasources` then deletes an empty one.
- The project lien, and that Google changes a running VM's subnet as the provider asks.
- That cloud-init on the image runs `user-data` once, and whether a VM made anew from the same disk
  runs it again.
- That a VM deleted by hand, which the next run makes again from the same disk, stays linked to the
  backup plan. Check it in the console.
- Whether cloud-init runs the script again on a VM restored from a backup, and that the restore
  command's `--metadata` keeps it from doing so.
- That the schedule's snapshots carry the labels.
- That people with read access can't get at what is on the disk, in a snapshot or in a backup.
- The grants and restore steps, none of which has been run.
