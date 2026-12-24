variable "context" {
  description = "Where the module runs: `boundary`, `naming`, `tags`, `network` and `guardrails`."
  type        = any
}

variable "resource_group" {
  description = "Name of the resource group to create it in."
  type        = string
}

variable "name" {
  description = "The resource part of the server's name."
  type        = string
}

variable "size" {
  description = "small, medium or large."
  type        = string

  validation {
    condition     = contains(["small", "medium", "large"], var.size)
    error_message = "size must be small, medium or large."
  }
}

variable "backup_days" {
  description = "How many days backups are kept."
  type        = number

  validation {
    condition     = var.backup_days >= 7 && var.backup_days <= 35 && floor(var.backup_days) == var.backup_days
    error_message = "backup_days must be a whole number from 7 to 35."
  }
}

variable "high_availability" {
  description = "Whether a standby in another zone takes over if the database fails."
  type        = bool

  # Azure offers no standby for the burstable servers that small is.
  validation {
    condition     = !(var.high_availability && var.size == "small")
    error_message = "high_availability needs size medium or large."
  }
}

variable "admin" {
  description = "The managed identity that signs in, as the server's only administrator. Its name becomes the database user."
  type = object({
    name         = string
    principal_id = string
  })

  # PostgreSQL cuts longer names.
  validation {
    condition     = length(var.admin.name) >= 1 && length(var.admin.name) <= 63
    error_message = "admin.name must be 1 to 63 characters long."
  }
}

variable "subnet_id" {
  description = "Subnet that holds the database's private address."
  type        = string

  validation {
    condition     = can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft[.]Network/virtualNetworks/[^/]+/subnets/[^/]+$", var.subnet_id))
    error_message = "subnet_id must be the resource ID of a subnet."
  }
}

variable "private_dns_zones" {
  description = "Resource IDs of the company's private DNS zones, by zone name."
  type        = map(string)
  default     = {}
}
