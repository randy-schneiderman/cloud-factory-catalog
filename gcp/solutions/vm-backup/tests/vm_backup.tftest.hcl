# The VM, its disk, its snapshots and its backups, as planned. IDs the cloud would give are
# overridden, so that what is linked to what can be seen at plan time.

mock_provider "google" {
  source = "../../mocks"
}

override_resource {
  override_during = plan
  target          = google_compute_disk.boot
  values          = { self_link = "https://www.googleapis.com/compute/v1/projects/acme-orders-dev/zones/us-east1-b/disks/the-boot-disk" }
}

override_resource {
  override_during = plan
  target          = google_compute_instance.this
  values = {
    id                = "projects/acme-orders-dev/zones/us-east1-b/instances/the-vm"
    network_interface = { network_ip = "10.20.0.9" }
  }
}

override_resource {
  override_during = plan
  target          = google_backup_dr_backup_vault.this
  values          = { id = "projects/acme-orders-dev/locations/us-east1/backupVaults/the-vault" }
}

override_resource {
  override_during = plan
  target          = google_backup_dr_backup_plan.this
  values          = { id = "projects/acme-orders-dev/locations/us-east1/backupPlans/the-plan" }
}

variables {
  context = {
    boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east1" }
    naming   = { pattern = "acme-orders-dev-{resource}" }
    tags     = { app = "orders" }
    network = {
      id = "projects/acme-network/global/networks/shared-dev"
      subnets = [
        "projects/acme-network/regions/us-west1/subnetworks/data",
        "projects/acme-network/regions/us-east1/subnetworks/apps",
        "projects/acme-network/regions/us-east1/subnetworks/data",
      ]
    }
    guardrails = { public_ip = { value = "denied", enforced_by = "cloud" } }
  }
}

run "private_and_hardened" {
  command = plan

  assert {
    condition     = length(google_compute_instance.this.network_interface) == 1
    error_message = "the VM must have one network interface"
  }

  assert {
    condition     = length(google_compute_instance.this.network_interface[0].access_config) == 0 && length(google_compute_instance.this.network_interface[0].ipv6_access_config) == 0 && google_compute_instance.this.can_ip_forward != true
    error_message = "the VM may have no external address, and may not forward packets"
  }

  assert {
    condition     = google_compute_instance.this.network_interface[0].subnetwork == "projects/acme-network/regions/us-east1/subnetworks/apps"
    error_message = "by default the VM is in the first subnet of the boundary's region"
  }

  assert {
    condition     = google_compute_instance.this.shielded_instance_config[0].enable_secure_boot && google_compute_instance.this.shielded_instance_config[0].enable_vtpm && google_compute_instance.this.shielded_instance_config[0].enable_integrity_monitoring
    error_message = "Shielded VM must be on, all three parts"
  }

  assert {
    condition     = google_compute_instance.this.metadata == tomap({ enable-oslogin = "TRUE", block-project-ssh-keys = "TRUE" })
    error_message = "sign-in must be by OS Login, and keys set on the project must not work"
  }

  assert {
    condition     = google_compute_instance.this.deletion_protection && !google_compute_instance.this.boot_disk[0].auto_delete
    error_message = "the VM is protected from deletion, and its disk outlives it"
  }

  assert {
    condition     = google_compute_instance.this.allow_stopping_for_update
    error_message = "a change of size or subnet stops the VM instead of failing"
  }

  assert {
    condition     = google_compute_instance.this.metadata_startup_script == null && length(google_compute_instance.this.scheduling) == 0
    error_message = "no startup script of our own, and the VM is not preemptible"
  }

  assert {
    condition     = alltrue([for api in google_project_service.this : api.disable_on_destroy == false])
    error_message = "removing the item must not switch off an API that others use"
  }

  assert {
    condition     = google_compute_disk.boot.image == "ubuntu-os-cloud/ubuntu-2404-lts-amd64" && google_compute_instance.this.boot_disk[0].source == "https://www.googleapis.com/compute/v1/projects/acme-orders-dev/zones/us-east1-b/disks/the-boot-disk"
    error_message = "the VM boots its own disk, made from the Ubuntu LTS image family"
  }

  assert {
    condition     = google_compute_instance.this.zone == "us-east1-b" && google_compute_disk.boot.zone == "us-east1-b"
    error_message = "the VM and its disk are in a zone of the boundary's region"
  }

  assert {
    condition     = sort(keys(google_project_service.this)) == tolist(["backupdr.googleapis.com", "compute.googleapis.com"])
    error_message = "the item must enable the APIs it uses"
  }
}

run "its_own_identity" {
  command = plan

  override_resource {
    override_during = plan
    target          = module.identity.google_service_account.this
    values          = { email = "the-vm@acme-orders-dev.iam.gserviceaccount.com" }
  }

  assert {
    condition     = length(google_compute_instance.this.service_account) == 1 && google_compute_instance.this.service_account[0].email == "the-vm@acme-orders-dev.iam.gserviceaccount.com" && google_compute_instance.this.service_account[0].scopes == toset(["https://www.googleapis.com/auth/cloud-platform"])
    error_message = "the VM runs as its own service account, limited by that account's roles"
  }

  assert {
    condition = { for role, grant in google_project_iam_member.vm : role => "${grant.project} ${grant.role} ${grant.member}" } == {
      "roles/logging.logWriter"       = "acme-orders-dev roles/logging.logWriter serviceAccount:the-vm@acme-orders-dev.iam.gserviceaccount.com"
      "roles/monitoring.metricWriter" = "acme-orders-dev roles/monitoring.metricWriter serviceAccount:the-vm@acme-orders-dev.iam.gserviceaccount.com"
    }
    error_message = "the VM may write logs and metrics, and has no other role"
  }

  assert {
    condition     = output.instance_identity == "the-vm@acme-orders-dev.iam.gserviceaccount.com"
    error_message = "instance_identity is the VM's service account"
  }
}

run "snapshots" {
  command = plan

  assert {
    condition     = google_compute_resource_policy.snapshots.region == "us-east1" && google_compute_resource_policy.snapshots.snapshot_schedule_policy[0].retention_policy[0].max_retention_days == 2
    error_message = "by default snapshots are kept 2 days"
  }

  assert {
    condition     = google_compute_resource_policy.snapshots.snapshot_schedule_policy[0].retention_policy[0].on_source_disk_delete == "APPLY_RETENTION_POLICY" && google_compute_resource_policy.snapshots.snapshot_schedule_policy[0].schedule[0].daily_schedule[0].days_in_cycle == 1
    error_message = "a snapshot is taken daily, and expires also once its disk is gone"
  }

  assert {
    condition     = toset(google_compute_resource_policy.snapshots.snapshot_schedule_policy[0].snapshot_properties[0].storage_locations) == toset(["us-east1"])
    error_message = "snapshots are stored in the boundary's region, not in Google's default multi-region"
  }

  # The provider's default_labels do not reach the snapshots a schedule makes.
  assert {
    condition     = google_compute_resource_policy.snapshots.snapshot_schedule_policy[0].snapshot_properties[0].labels == tomap({ app = "orders" })
    error_message = "the snapshots must carry the boundary's tags"
  }

  assert {
    condition     = google_compute_disk_resource_policy_attachment.snapshots.name == google_compute_resource_policy.snapshots.name && google_compute_disk_resource_policy_attachment.snapshots.disk == google_compute_disk.boot.name && google_compute_disk_resource_policy_attachment.snapshots.zone == "us-east1-b"
    error_message = "the snapshot schedule must be on the VM's disk"
  }
}

run "backups" {
  command = plan

  assert {
    condition     = google_backup_dr_backup_vault.this.location == "us-east1" && google_backup_dr_backup_plan.this.location == "us-east1" && google_backup_dr_backup_plan_association.this.location == "us-east1"
    error_message = "the vault, the plan and its link are in the boundary's region"
  }

  assert {
    condition     = google_backup_dr_backup_vault.this.backup_minimum_enforced_retention_duration == "604800s" && google_backup_dr_backup_vault.this.effective_time == null && google_backup_dr_backup_vault.this.force_delete != true && google_backup_dr_backup_vault.this.ignore_inactive_datasources != true && google_backup_dr_backup_vault.this.ignore_backup_plan_references != true
    error_message = "the vault holds each backup at least 7 days, is not locked, and is never emptied by force"
  }

  assert {
    condition     = google_backup_dr_backup_vault.this.access_restriction == "WITHIN_ORGANIZATION" && google_backup_dr_backup_vault.this.deletion_policy == "DELETE"
    error_message = "only the organization reaches the vault, and a removal does not merely forget it"
  }

  assert {
    condition     = google_backup_dr_backup_plan_association.this.deletion_policy == "PREVENT"
    error_message = "a removal by mistake must be refused before the backups stop"
  }

  assert {
    condition     = google_backup_dr_backup_plan.this.backup_rules[0].standard_schedule[0].backup_window[0].start_hour_of_day == 0 && google_backup_dr_backup_plan.this.backup_rules[0].standard_schedule[0].backup_window[0].end_hour_of_day == 6 && google_backup_dr_backup_plan.this.backup_rules[0].standard_schedule[0].time_zone == "UTC"
    error_message = "the backup window is six hours from midnight UTC"
  }

  assert {
    condition     = google_backup_dr_backup_plan.this.backup_vault == "projects/acme-orders-dev/locations/us-east1/backupVaults/the-vault" && google_backup_dr_backup_plan.this.resource_type == "compute.googleapis.com/Instance"
    error_message = "the plan backs up VMs into this item's vault"
  }

  assert {
    condition     = length(google_backup_dr_backup_plan.this.backup_rules) == 1 && google_backup_dr_backup_plan.this.backup_rules[0].backup_retention_days == 30 && google_backup_dr_backup_plan.this.backup_rules[0].standard_schedule[0].recurrence_type == "DAILY"
    error_message = "by default a backup is taken daily and kept 30 days"
  }

  assert {
    condition     = google_backup_dr_backup_plan_association.this.backup_plan == "projects/acme-orders-dev/locations/us-east1/backupPlans/the-plan" && google_backup_dr_backup_plan_association.this.resource == "projects/acme-orders-dev/zones/us-east1-b/instances/the-vm" && google_backup_dr_backup_plan_association.this.resource_type == "compute.googleapis.com/Instance"
    error_message = "the plan must be linked to the VM"
  }
}

run "defaults" {
  command = plan

  assert {
    condition     = google_compute_instance.this.name == "acme-orders-dev-vm" && google_compute_instance.this.machine_type == "e2-small" && google_compute_disk.boot.size == 50
    error_message = "by default: the name vm, a small VM and a 50 GB disk"
  }

  assert {
    condition     = output.instance_id == "projects/acme-orders-dev/zones/us-east1-b/instances/the-vm" && output.private_ip == "10.20.0.9"
    error_message = "the outputs are the VM's full ID and its internal address"
  }
}

run "settings_arrive" {
  command = plan

  variables {
    name          = "one"
    size          = "medium"
    disk_gb       = 200
    backup_days   = 90
    snapshot_days = 5
    subnet        = "data"
  }

  assert {
    condition = alltrue([for name in [
      google_compute_instance.this.name,
      google_compute_disk.boot.name,
      google_compute_resource_policy.snapshots.name,
      google_backup_dr_backup_vault.this.backup_vault_id,
      google_backup_dr_backup_plan.this.backup_plan_id,
      google_backup_dr_backup_plan_association.this.backup_plan_association_id,
    ] : name == "acme-orders-dev-one"])
    error_message = "every part carries the use's name"
  }

  assert {
    condition     = google_compute_instance.this.machine_type == "e2-standard-2" && google_compute_disk.boot.size == 200
    error_message = "size and disk_gb must arrive"
  }

  assert {
    condition     = google_backup_dr_backup_plan.this.backup_rules[0].backup_retention_days == 90 && google_compute_resource_policy.snapshots.snapshot_schedule_policy[0].retention_policy[0].max_retention_days == 5
    error_message = "backup_days and snapshot_days must arrive"
  }

  assert {
    condition     = google_backup_dr_backup_vault.this.backup_minimum_enforced_retention_duration == "604800s"
    error_message = "a longer backup_days must not lengthen how long the vault holds a backup against deletion"
  }

  assert {
    condition     = google_compute_instance.this.network_interface[0].subnetwork == "projects/acme-network/regions/us-east1/subnetworks/data"
    error_message = "the VM must be in the named subnet"
  }
}

run "set_up_once" {
  command = plan

  variables {
    cloud_init = "#cloud-config\npackages: [nginx]\n"
  }

  assert {
    condition     = google_compute_instance.this.metadata == tomap({ enable-oslogin = "TRUE", block-project-ssh-keys = "TRUE", user-data = "#cloud-config\npackages: [nginx]\n" })
    error_message = "cloud_init must arrive as user-data, beside the sign-in settings"
  }

  assert {
    condition     = google_compute_instance.this.metadata_startup_script == null
    error_message = "a startup script would run at every start, not once"
  }
}

run "takes_a_script" {
  command = plan

  variables {
    cloud_init = "#!/bin/sh\ntrue\n"
  }

  assert {
    condition     = google_compute_instance.this.metadata["user-data"] == "#!/bin/sh\ntrue\n"
    error_message = "a script must arrive as it is"
  }
}

run "refuses_other_text" {
  command = plan

  variables {
    cloud_init = "apt-get install nginx"
  }

  expect_failures = [var.cloud_init]
}

run "large" {
  command = plan

  variables {
    size = "large"
  }

  assert {
    condition     = google_compute_instance.this.machine_type == "e2-standard-4"
    error_message = "large is e2-standard-4"
  }
}

run "refuses_another_regions_subnet" {
  command = plan

  variables {
    subnet = "nowhere"
  }

  expect_failures = [var.subnet]
}

run "refuses_a_network_without_a_subnet_here" {
  command = plan

  variables {
    context = {
      boundary = { cloud = "gcp", id = "acme-orders-dev", cloud_id = "acme-orders-dev", app = "orders", env = "dev", region = "europe-west1" }
      naming   = { pattern = "acme-orders-dev-{resource}" }
      network  = { id = "projects/acme-network/global/networks/shared-dev", subnets = ["projects/acme-network/regions/us-east1/subnetworks/apps"] }
    }
  }

  expect_failures = [var.context]
}
