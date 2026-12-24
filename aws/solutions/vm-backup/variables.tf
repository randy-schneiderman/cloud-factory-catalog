variable "context" {
  description = "Where the solution runs, as the factory passes it."
  type        = any

  validation {
    condition     = try(length(var.context.network.subnets) > 0, false)
    error_message = "vm-backup needs a network with at least one private subnet."
  }
}

variable "name" {
  description = "Name of this use, which keeps its resources apart from those of another use. Never change it later: the run fails, or what runs under the old name is removed."
  type        = string
  default     = "vm"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,18}[a-z0-9]$", var.name))
    error_message = "name must be 2 to 20 lower-case letters, digits or hyphens, start with a letter and not end in a hyphen."
  }
}

variable "size" {
  description = "How big to make what this item runs."
  type        = string
  default     = "small"
  nullable    = false

  validation {
    condition     = contains(["small", "medium", "large"], var.size)
    error_message = "size must be small, medium or large."
  }
}

variable "disk_gb" {
  description = "Size of the VM's disk in gigabytes."
  type        = number
  default     = 50
  nullable    = false

  validation {
    condition     = var.disk_gb >= 20 && var.disk_gb <= 1024 && floor(var.disk_gb) == var.disk_gb
    error_message = "disk_gb must be a whole number from 20 to 1024."
  }
}

variable "backup_days" {
  description = "How many days backups are kept."
  type        = number
  default     = 30
  nullable    = false

  validation {
    condition     = var.backup_days >= 7 && var.backup_days <= 365 && floor(var.backup_days) == var.backup_days
    error_message = "backup_days must be a whole number from 7 to 365."
  }
}

variable "snapshot_days" {
  description = "How many days disk snapshots are kept for a quick restore."
  type        = number
  default     = 2
  nullable    = false

  validation {
    condition     = var.snapshot_days >= 1 && var.snapshot_days <= 5 && floor(var.snapshot_days) == var.snapshot_days
    error_message = "snapshot_days must be a whole number from 1 to 5."
  }
}

variable "cloud_init" {
  description = "Script (#!) or cloud-config (#cloud-config) that sets the machine up when it is first made. Later changes do nothing, but it may run again on a machine restored from a backup, so make it safe to repeat. Never put a secret in it: whoever can see the machine can read it."
  type        = string
  default     = null

  validation {
    condition     = var.cloud_init == null || can(regex("^(#!|#cloud-config\\n)", var.cloud_init)) && try(length(var.cloud_init), 0) <= 12000
    error_message = "cloud_init must start with #! or with #cloud-config and a new line, and be at most 12000 characters."
  }
}
