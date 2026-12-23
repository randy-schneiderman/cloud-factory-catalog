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

- **Nobody can sign in yet.** The factory gives people read access only, and the deploy identity
  cannot grant sign-in. The platform team grants, to those who need it, `roles/compute.osLogin` or
  `roles/compute.osAdminLogin`, `roles/iam.serviceAccountUser` on the VM's service account and,
  to come through Identity-Aware Proxy, `roles/iap.tunnelResourceAccessor`.
- The network team must allow SSH in the host project, for example from Identity-Aware Proxy's range
  `35.235.240.0/20`. This item makes no firewall rule.
- With no external address the VM reaches the internet, for example for system updates, only if the
  network has a Cloud NAT or another way out.
- No logging or monitoring agent is installed. Install the Ops Agent to use the two roles.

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

In the console, open Backup and DR, then the vault's backups, choose the backup of this VM and
restore it as a **new** VM, with another name, in the same project and region. Copy the data back,
then delete that VM. It is not managed by the factory, so nothing protects or backs it up.

Whoever restores needs `roles/backupdr.restoreUser` and the right to create VMs. To put the restored
VM on the company network, the network team must first grant the vault's service agent
`roles/compute.networkUser` on the subnet in the host project. The vault shows that agent's email.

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

A change that would replace the disk is refused at plan time and changes nothing.

## Removing it

Taking the item out of the app spec does not finish. Ask the platform team first.

The pipeline removes the link to the backup plan, so **daily backups stop**, and then stops at the
VM's deletion protection, and at the vault while it holds backups. The VM, its disk, the snapshot
schedule and the backups stay. If that was a mistake, put the item back and apply.

To remove it on purpose:

1. Turn the VM's deletion protection off:
   `gcloud compute instances update VM --no-deletion-protection --zone=ZONE --project=PROJECT`.
2. Take the item out and run the pipeline. The VM, then the disk, go. The snapshots expire after
   `snapshot_days`.
3. The vault goes only when it is empty. Wait until the last backup expires, `backup_days` after it
   was taken, or delete the backups by hand once each is 7 days old. Then run the pipeline again.

While a vault holds backups under enforced retention, Google also puts a lien on the project, so
the project cannot be deleted.

## Not proven live

The tests use a simulated provider. The real provider was also run against a local stand-in for
Google's APIs, with no call to Google: the apply, what a changed setting updates or replaces, both
ways of removing the item, and that a run detaches a disk attached by hand. What Google itself does
is known from its documentation or from memory only:

- That the vault's service agent needs no role to back up a VM in its own project, and that the
  deploy identity's roles are enough to make the vault, the plan, the link and the schedule.
- That the link may fail right after a new vault, before its service agent is ready. If it does,
  run the pipeline again.
- That every region has a zone `b` with these machine types, and the image family's name.
- That Google takes this backup window, and a `backup_days` equal to the vault's 7 days.
- The vault's refusal to be deleted while it holds backups, the project lien, and that Google
  changes a running VM's subnet as the provider asks.
- The restore steps, none of which has been run.
