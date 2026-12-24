variable "context" {
  description = "Where the item runs, as the factory passes it."
  type        = any

  validation {
    condition     = length(try(var.context.network.subnets, [])) > 0
    error_message = "context.network must have a subnet, for the machine's address."
  }
}

variable "name" {
  description = "Name of this use, which keeps its resources apart from those of another use. Never change it later: the run fails, or what runs under the old name is removed."
  type        = string
  default     = "vm"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,18}[a-z0-9]$", var.name))
    error_message = "name must be 2 to 20 lower-case letters, digits and hyphens, starting with a letter and not ending with a hyphen."
  }
}

variable "size" {
  description = "How big to make what this item runs."
  type        = string
  default     = "small"

  validation {
    condition     = contains(["small", "medium", "large"], var.size)
    error_message = "size must be small, medium or large."
  }
}

# The image's disk is 30 GB, so main.tf refuses less than that.
variable "disk_gb" {
  description = "Size of the VM's disk in gigabytes."
  type        = number
  default     = 50

  validation {
    condition     = var.disk_gb >= 20 && var.disk_gb <= 1024 && floor(var.disk_gb) == var.disk_gb
    error_message = "disk_gb must be a whole number from 20 to 1024."
  }
}

variable "backup_days" {
  description = "How many days backups are kept."
  type        = number
  default     = 30

  validation {
    condition     = var.backup_days >= 7 && var.backup_days <= 365 && floor(var.backup_days) == var.backup_days
    error_message = "backup_days must be a whole number from 7 to 365."
  }
}

variable "snapshot_days" {
  description = "How many days disk snapshots are kept for a quick restore."
  type        = number
  default     = 2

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
    condition     = var.cloud_init == null || can(regex("^(#!|#cloud-config\n)", var.cloud_init))
    error_message = "cloud_init must start with #! for a script, or be a cloud-config whose first line is #cloud-config."
  }

  validation {
    condition     = var.cloud_init == null ? true : length(var.cloud_init) <= 12000
    error_message = "cloud_init must be at most 12000 characters long."
  }
}

variable "ssh_public_key" {
  description = "Public SSH key (RSA of at least 2048 bits, or ed25519) that signs in as azureuser, with root rights. It cannot be changed later."
  type        = string

  validation {
    condition     = can(regex("^(ssh-rsa|ssh-ed25519) AAAA[A-Za-z0-9+/]+={0,3}( [ -~]*)?$", var.ssh_public_key))
    error_message = "ssh_public_key must be one line: ssh-rsa or ssh-ed25519, the key, and a comment if you like. Never a private key."
  }
}

variable "subnet" {
  description = "Name of the subnet for the machine's address. Null: the network's first one."
  type        = string
  default     = null

  validation {
    condition     = var.subnet == null || contains([for subnet in try(var.context.network.subnets, []) : split("/", subnet)[10]], coalesce(var.subnet, "-"))
    error_message = "subnet must be one of the network's subnets: ${join(", ", [for subnet in try(var.context.network.subnets, []) : split("/", subnet)[10]])}."
  }
}
