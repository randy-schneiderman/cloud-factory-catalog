variable "context" {
  description = "Where the bucket is created, as the factory passes it."
  type        = any
}

variable "name" {
  description = "Name of the bucket within the boundary: letters, digits and hyphens."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.name))
    error_message = "name must be lower-case letters, digits and hyphens, not starting or ending with a hyphen."
  }
}

variable "archive_after_days" {
  description = "Days after which objects move to an archive storage class. null: they never do."
  type        = number
  default     = null

  validation {
    condition = var.archive_after_days == null ? true : (
    var.archive_after_days >= 1 && var.archive_after_days == floor(var.archive_after_days))
    error_message = "archive_after_days must be a whole number of days, at least 1, or null."
  }
}

variable "expire_after_days" {
  description = "Days after which current objects are deleted. null: they never are."
  type        = number
  default     = null

  validation {
    condition = var.expire_after_days == null ? true : (
    var.expire_after_days >= 1 && var.expire_after_days == floor(var.expire_after_days))
    error_message = "expire_after_days must be a whole number of days, at least 1, or null."
  }

  validation {
    condition = var.expire_after_days == null || var.archive_after_days == null ? true : (
    var.expire_after_days > var.archive_after_days)
    error_message = "expire_after_days must be greater than archive_after_days."
  }
}
