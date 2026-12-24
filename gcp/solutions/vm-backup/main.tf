module "resource_name" {
  source     = "../../modules/names"
  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 63
}

locals {
  project = var.context.boundary.cloud_id
  region  = var.context.boundary.region
  # Every region has a zone b, as far as Google's list of zones goes. Picking one from the zones
  # that are up at the moment could move the VM, and its disk with it, on a later run.
  zone = "${local.region}-b"

  # The validations of context and subnet make sure that there is one.
  subnet_id = [for subnet in var.context.network.subnets : subnet
    if split("/", subnet)[3] == local.region
  && (var.subnet == null || split("/", subnet)[5] == var.subnet)][0]

  machine_types = {
    small  = "e2-small"
    medium = "e2-standard-2"
    large  = "e2-standard-4"
  }

  # How long the vault refuses to delete a backup, whoever asks. Not backup_days: for as long as
  # this, neither the vault nor the project can be deleted. 7 is also the least backup_days.
  enforced_days = 7
}

resource "google_project_service" "this" {
  for_each = toset(["backupdr.googleapis.com", "compute.googleapis.com"])

  project            = local.project
  service            = each.value
  disable_on_destroy = false
}

# The VM's own service account. It may write logs and metrics, and has no other right.
module "identity" {
  source  = "../../modules/workload-identity"
  context = var.context
  name    = var.name
}

# Here rather than by the module, so that the tests see which roles there are.
resource "google_project_iam_member" "vm" {
  for_each = toset(["roles/logging.logWriter", "roles/monitoring.metricWriter"])

  project = local.project
  role    = each.value
  member  = "serviceAccount:${module.identity.email}"
}

# A disk of its own, so that it can grow in place and outlives the VM.
resource "google_compute_disk" "boot" {
  project = local.project
  zone    = local.zone
  name    = module.resource_name.value
  type    = "pd-balanced"
  size    = var.disk_gb
  image   = "ubuntu-os-cloud/ubuntu-2404-lts-amd64"

  lifecycle {
    # The family's newest image changes often, and a new image would mean a new, empty disk.
    ignore_changes = [image]
    # A smaller disk_gb, another name or another region would replace it, and lose what it holds.
    prevent_destroy = true
  }

  depends_on = [google_project_service.this]
}

# Snapshots: quick to restore, kept a few days, gone with the project.
resource "google_compute_resource_policy" "snapshots" {
  project = local.project
  region  = local.region
  name    = module.resource_name.value

  snapshot_schedule_policy {
    schedule {
      daily_schedule {
        days_in_cycle = 1
        start_time    = "22:00"
      }
    }

    retention_policy {
      max_retention_days    = var.snapshot_days
      on_source_disk_delete = "APPLY_RETENTION_POLICY"
    }

    # Left out, Google stores them in a multi-region, outside the boundary's regions.
    snapshot_properties {
      storage_locations = [local.region]
      # The provider's default_labels do not reach the snapshots.
      labels = var.context.tags
    }
  }

  depends_on = [google_project_service.this]
}

resource "google_compute_disk_resource_policy_attachment" "snapshots" {
  project = local.project
  zone    = local.zone
  disk    = google_compute_disk.boot.name
  name    = google_compute_resource_policy.snapshots.name
}

# No access_config: no external address.
resource "google_compute_instance" "this" {
  project      = local.project
  zone         = local.zone
  name         = module.resource_name.value
  machine_type = local.machine_types[var.size]

  deletion_protection = true
  # A new size stops the VM, changes it and starts it again.
  allow_stopping_for_update = true

  boot_disk {
    source      = google_compute_disk.boot.self_link
    auto_delete = false
  }

  network_interface {
    subnetwork = local.subnet_id
  }

  shielded_instance_config {
    enable_secure_boot          = true
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  # cloud-init on Google's Ubuntu images runs user-data when the VM is first made.
  metadata = merge({
    enable-oslogin         = "TRUE"
    block-project-ssh-keys = "TRUE"
  }, var.cloud_init == null ? {} : { "user-data" = var.cloud_init })

  # The scope allows every API, so that the account's roles alone decide.
  service_account {
    email  = module.identity.email
    scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  lifecycle {
    # cloud-init would not run a new text on this VM, so a change to it does nothing here either.
    ignore_changes = [metadata["user-data"]]
  }

  # The attachment: a removal that stops here, at deletion protection, keeps the snapshots going.
  depends_on = [google_compute_disk_resource_policy_attachment.snapshots, google_project_iam_member.vm]
}

# Backups: the whole VM, kept apart from it, where nobody can delete them for a while.
# No force or ignore argument: the vault is not deleted while it holds a backup.
resource "google_backup_dr_backup_vault" "this" {
  project         = local.project
  location        = local.region
  backup_vault_id = module.resource_name.value
  # The provider's defaults, spelled out so that a test holds them.
  access_restriction = "WITHIN_ORGANIZATION"
  deletion_policy    = "DELETE"
  # Not locked: with no effective_time, the period can still be changed.
  backup_minimum_enforced_retention_duration = "${local.enforced_days * 86400}s"

  depends_on = [google_project_service.this]
}

resource "google_backup_dr_backup_plan" "this" {
  project        = local.project
  location       = local.region
  backup_plan_id = module.resource_name.value
  resource_type  = "compute.googleapis.com/Instance"
  backup_vault   = google_backup_dr_backup_vault.this.id

  backup_rules {
    rule_id               = "daily"
    backup_retention_days = var.backup_days

    standard_schedule {
      recurrence_type = "DAILY"
      time_zone       = "UTC"

      backup_window {
        start_hour_of_day = 0
        end_hour_of_day   = 6
      }
    }
  }
}

# The vault and the VM are in one project, so the vault's service agent needs no role to take backups.
# Restoring takes grants that are made by hand: see the README.
resource "google_backup_dr_backup_plan_association" "this" {
  project                    = local.project
  location                   = local.region
  backup_plan_association_id = module.resource_name.value
  backup_plan                = google_backup_dr_backup_plan.this.id
  resource                   = google_compute_instance.this.id
  resource_type              = "compute.googleapis.com/Instance"

  # Terraform removes this before anything it depends on, so without this a removal by mistake would
  # stop the backups and only then be refused at the VM. Refused here, nothing at all is changed.
  deletion_policy = "PREVENT"
}
