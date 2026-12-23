variable "context" {
  description = "Where the database is created, as the factory passes it. Its network must be set."
  type        = any
}

variable "name" {
  description = "Name of the database server within the boundary."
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
  description = "Days that daily backups are kept."
  type        = number

  validation {
    condition     = var.backup_days >= 1 && var.backup_days <= 35 && floor(var.backup_days) == var.backup_days
    error_message = "backup_days must be a whole number from 1 to 35: 0 would switch backups off."
  }
}

variable "high_availability" {
  description = "Keep a standby in another zone that takes over."
  type        = bool
}

variable "client_security_group_id" {
  description = "The one security group that may reach the database."
  type        = string
}
