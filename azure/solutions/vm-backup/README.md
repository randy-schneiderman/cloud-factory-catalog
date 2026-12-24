# azure/vm-backup

A private Linux virtual machine on the company network, with two ways back: instant-restore snapshots
for the last days and a daily backup in a Recovery Services vault.

| Setting | Meaning | Default |
|---|---|---|
| `ssh_public_key` | azure only: the public SSH key that signs in, RSA of at least 2048 bits or ed25519 | required |
| `name` | keeps two uses in one boundary apart. Never change it | `vm` |
| `size` | `small` (`Standard_B2als_v2`, 2 vCPU, 4 GiB), `medium` (`Standard_D2s_v5`, 2 vCPU, 8 GiB) or `large` (`Standard_D4s_v5`, 4 vCPU, 16 GiB) | `small` |
| `disk_gb` | size of the disk, **at least 30** on azure, at most 1024. Never lower it | 50 |
| `backup_days` | how long each daily backup is kept, 7 to 365. It can be raised, not lowered | 30 |
| `snapshot_days` | how long the snapshots for a quick restore are kept, 1 to 5 | 2 |
| `cloud_init` | a script or cloud-config that sets the machine up when it is first made | none |
| `subnet` | azure only: name of the subnet for the machine's address | the network's first one |

None of the three sizes has a temporary disk, since Azure refuses a resize between a size with one and
a size without.

The shared rule accepts a `disk_gb` of 20 to 29. The plan refuses it: the image's disk is 30 GB.

| Output | Meaning |
|---|---|
| `instance_id` | resource ID of the machine |
| `private_ip` | its address on the company network. It is not reserved: a machine made anew may get another |
| `instance_identity` | object ID of the managed identity the machine runs as |

That identity **starts with no role**. The team can only read, so someone who may assign roles, such as
the platform team, grants it what it needs on your resources:

```sh
az role assignment create --assignee-object-id <instance_identity> --assignee-principal-type ServicePrincipal \
  --role "Storage Blob Data Reader" --scope <resource ID>
```

## What it builds

- A resource group, named from your naming pattern, and a second one, `<group>_rp1`, where Azure
  Backup keeps restore points. It is made first, so that it has the company's tags.
- An Ubuntu 24.04 LTS (Gen2) machine with trusted launch (secure boot and vTPM), no public address and
  no password. The image is the newest when the machine is made. A newer one changes nothing later, so
  **patching the system is yours**.
- A network security group on its interface that refuses everything from the internet. **Azure's default
  rules let the whole company network in, on every port.** Rules that the network team or your company's
  automation adds to the group stay.
- A managed identity of its own, through [`workload-identity`](../../modules/workload-identity/README.md),
  with no roles. Grant it roles on your own resources.
- A vault that is immutable (unlocked), zone-redundant and closed to public networks, with Azure Monitor
  alerts for failed jobs, a daily backup policy (Enhanced, 23:00 UTC) and the machine's protection by it.
  A run turns that protection on again if someone stopped or suspended it. Azure's soft delete keeps
  deleted backups for 14 days unless your company set otherwise.

**Encryption at host is off** in 0.1.0. Azure encrypts the disk and the backups at rest with its own
keys, but **the cache the host keeps of the disk is not encrypted**. Turning it on needs the feature
`Microsoft.Compute/EncryptionAtHost` registered in each subscription first, a later step for the `account`
item.

## Before you use it

- The resource providers `Microsoft.Compute`, `Microsoft.ManagedIdentity`, `Microsoft.Network` and
  `Microsoft.RecoveryServices` are registered, as [here](../../README.md).
- The network team provides the subnet, in the boundary's region.
- The region has availability zones: the vault is zone-redundant.
- **Give the machine a way out before the first apply**, if `cloud_init` or anything on it downloads.
  With no public address it reaches package mirrors only through what the company's network has: a NAT
  gateway, a firewall, a proxy or a mirror. Azure's new virtual networks give no way out by themselves.
- Have the key pair ready. The private key stays with you; the factory never sees it.
- Do [what a restore needs](#before-an-emergency) now, not on the day you need it.

## After the first apply

Nothing is backed up before the first run at 23:00 UTC. After it, **the platform team**:

1. checks that the vault holds a restore point for the machine (vault, **Backup items**);
2. routes the vault's job alerts to someone, for example with an Azure Monitor action group and an alert
   processing rule. The alerts are raised, but **until then nobody is told** that a backup failed;
3. tries a restore, [as below](#on-the-day). Deleting the restored machine needs a policy exemption.

## Signing in

From the company network: `ssh azureuser@<private_ip>`. `azureuser` can use `sudo`, so **whoever holds
the private key has root**, whatever their Azure rights, and can act as the machine's identity.

**There is no Microsoft Entra sign-in.** The key belongs to no person: Azure does not log who used it, and
the key of someone who has left **works until it is removed on the machine**. Add and remove keys there,
in `~/.ssh/authorized_keys`: `ssh_public_key` cannot be changed later.

## Setting the machine up

`cloud_init` is a script, starting with `#!`, or a cloud-config, starting with the line
`#cloud-config`, of at most 12000 characters. It is the machine's custom data, which cloud-init runs
**once, when the machine is first made**. Changing or removing it later does nothing, and neither does
adding it to a machine made without it. A new script needs a new use.

- **It may run again after a restore.** cloud-init runs "once per machine" by the machine's ID, and a
  machine made from a backup has a new one, with a disk that already holds your data. **Write it so that
  this does no harm:** never format a disk, empty a folder or a database, or overwrite a file that is
  there. Check first.
- **No secrets in it, or in what it prints.** It is in the Terraform state, whoever is on the machine can
  read it, and its output can reach the serial log that boot diagnostics keeps.
- Read its log on the machine, in `/var/log/cloud-init-output.log`. The serial log, under the machine's
  Boot diagnostics, shows the start without signing in. Seeing it takes more than reading the machine:
  the team's `Reader` role probably cannot (not proven live). Ask the platform team.

## Snapshots and backups

Azure Backup takes one backup a day. The snapshot it starts from is kept beside the disk for
`snapshot_days`, for a quick restore. The copy in the vault is kept for `backup_days`. Nothing is taken
before the first run at 23:00 UTC. See [After the first apply](#after-the-first-apply) for the check and
the alerts.

## Restoring

People in the team can only read. **The platform team restores, by hand.**

### Before an emergency

The factory makes none of these.

| Who | Does |
|---|---|
| platform team | makes sure that whoever restores has `Backup Operator` on the vault and `Contributor` on a resource group to restore into |
| platform team | makes that resource group, with every required tag, or the account's policy refuses it. Not one of this item's groups: a removal would stop at it |
| platform team | makes a staging storage account there, in the same region. The portal asks for one. It takes no shared keys, so grant the vault's own identity `Storage Blob Data Contributor` on it, and `Contributor` on the target group |
| network team | lets whoever restores join the subnet, for example with the role `factory-subnet-join-<boundary ID>` on the subnet |

Then **try one restore** after the first backup. Deleting a machine made by a restore needs a policy
exemption. So does deleting the staging storage account, and its containers if it has any: the account's
policies [refuse both](../account/README.md#deleting-what-holds-data).

### On the day

The platform team opens the vault, **Backup items**, **Azure Virtual Machine**, the machine, and picks
a restore point. There are two ways.

**The machine is still there:** restore the disk only and copy the data back. Nothing on the restored
disk runs.

1. **Restore VM**, **Restore disks**, into the target group, with the staging account and the vault's
   managed identity.
2. Attach the restored disk to the machine as a data disk
   (`az vm disk attach --resource-group GROUP --vm-name VM --name DISK_ID`), mount it read-only on the
   machine and copy what you need.
3. Unmount, detach and delete the disk. **Detach it before the machine is restarted:** it is a copy of
   the system disk, with the same labels.

**The machine is lost:** make a new one from the backup.

> **Warning: `cloud_init` may run again when the restored machine first starts, on the disk that holds
> the data you are recovering.** Read your script before you start. If it could harm existing data,
> restore the disk only, as above, and attach it to a machine that does not run the script.

A restored machine starts the same services as the old one. If that one still runs, or comes back,
**scheduled jobs could run twice**.

1. **Restore VM**, **Create new virtual machine**: a new name, the target group, the network and subnet,
   the staging account and the vault's managed identity. Do not give it a public address: the policy
   refuses one.
2. Copy the data off over the company network, then delete the restored machine, its disk and its
   interface. The account's policy refuses to delete any virtual machine but those of an AKS cluster, so it needs
   [an exemption of its own](../account/README.md#deleting-what-holds-data). It has no security group or identity of this item, and nothing backs it up.

**Do not choose "Replace existing".** The machine's disk would get another name, and every later
pipeline run would stop, since it would have to make the machine anew.

## Changing it later

| Setting | What a change does |
|---|---|
| `name` | **never change it.** It would mean new, empty resources, so the plan fails |
| `ssh_public_key` | nothing: **the plan fails**. Change keys on the machine |
| `size` | **stops the machine**, changes it and starts it again. If Azure refuses the new size (no quota, not offered there), the machine **stays off until the platform team starts it** |
| `disk_gb` | a larger disk: stops the machine, grows the disk and starts it. The system takes the space at boot. **A smaller one fails at Azure and leaves the machine stopped:** put the old value back and run again, then start it |
| `backup_days` | raising it changes the policy. Lowering it is refused by the immutable vault |
| `snapshot_days` | changes the policy. Nothing restarts |
| `cloud_init` | nothing |
| `subnet` | moves the interface. `private_ip` changes, and the machine may restart |

## Removing it

**Only the platform team can start this.** Two things refuse a removal that was not prepared:

- The vault is immutable, so Azure refuses to delete backups that have not expired. Backup protection is
  the first thing a run would remove, so **once a backup exists, the run stops there: nothing is removed
  and backups go on.**
- The account's policy `factory-keep-data` [refuses to delete](../account/README.md#deleting-what-holds-data) the
  virtual machine, and its resource group with it.

A refused removal leaves the machine running: the provider asks Azure to delete it without stopping it
first. If the item was taken out by mistake, put it back.

**While no restore point exists, only the second one holds.** That is the first day, before the first
backup, or after backups have failed for longer than `backup_days`. A run with the item taken out then
fails at the machine, after it removed the backup protection: the machine and its disk stay, **but it is
no longer backed up**. Put the item back **the same day**: one run recovers the soft-deleted protection.
Tell the platform team. A `CanNotDelete` lock on the item's first group, which the pipeline cannot remove,
stops even that. Lift it before a removal, and never lock the `_rp1` group.

To remove it on purpose:

1. **This deletes the backups and the disk.** Copy off what you need.
2. The platform team lifts `factory-keep-data` for **this machine**, one exemption, as
   [the account's README says](../account/README.md#deleting-what-holds-data). It can take up to half an
   hour to work. Then it turns the vault's immutability off:

   ```sh
   az backup vault update --name VAULT --resource-group GROUP --immutability-state Disabled
   ```

3. Take the item out of the app spec and run the pipeline. Backups stop and are **soft deleted**, and
   the machine and its disk are deleted. The run ends in an error: the vault holds the soft-deleted
   backups, and `<group>_rp1` may still hold restore points. Azure keeps them for **14 days**, unless your
   company set it longer. Until then **every pipeline run of this app fails at the vault**, though it still
   applies the app's other changes. While `_rp1` holds something, the run waits some minutes before it
   fails.
4. Run the pipeline again after that. It removes the rest. The platform team deletes the exemption, if it did not
   go with the machine.

To have green runs sooner, the platform team can take what is left of the item (the vault and its policy,
the restore point group and the main group) out of the Terraform state (`terraform state rm`), and delete
it by hand once Azure lets go of the backups. Nothing else removes it then, so note it down.
Until it is deleted, the item cannot be put back under the same name: Azure says that it already exists.

Within the soft delete period the backups can be recovered (`az backup protection undelete`) and
restored from, but the machine itself is gone.

## What would replace the machine

`name`, `ssh_public_key`, and the company's naming pattern or the boundary's region would replace it.
**The plan fails**, before anything changes, and the account's policy would refuse the deletion too. A
replacement on purpose is a new use with another `name`: copy the data over, then remove the old one as
above.

## Not proven live

The tests use a simulated provider. The real provider was also run against a local stand-in for Azure's
API, with no call to Azure: the apply, a second plan, the refused removals and the removal on purpose.
What Azure itself does is known from search excerpts of its documentation, or from memory:

- The account's refusal to delete the machine, and its exemption.
- That a `CanNotDelete` lock on the group refuses the removal of the backup protection.
- That a stopped or suspended protection is turned on again by a run, and that Azure accepts the vault's
  alert settings.
- That an immutable vault refuses to delete a protected machine that has restore points, and that it
  refuses a lower `backup_days`. Whether it also refuses a lower `snapshot_days` is not known.
- That Azure Backup uses the group `<group>_rp1` that is there, and that its service may make restore
  points in it.
- That soft delete is on for a new vault in your region. The provider has no setting for it.
- That the vault can back the machine up with public network access off. Restoring single files from a
  backup needs a private endpoint then, which this item does not make.
- That `Standard_B2als_v2` has no temporary disk (documentation, from search), and that Azure takes a
  restored copy or a resize between these sizes.
- That Azure takes these machine sizes with trusted launch in your region, the image's name, and a
  disk of 30 GB for it.
- That the deploy identity's roles are enough to make all of this.
- The restore steps, the roles they need, restoring through the vault's identity into a storage account
  without shared keys, and every `az` command here.
- What a change of `size` or `subnet` restarts.
- Whether a restored machine runs `cloud_init` again. It follows from how cloud-init tells machines
  apart; it may also find no script at all on a restored machine.
