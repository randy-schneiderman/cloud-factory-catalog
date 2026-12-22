variable "context" {
  description = "Where the item runs, as the factory passes it."
  type        = any
}

variable "name" {
  description = "The resource part of the bucket name."
  type        = string
}

variable "archive_after_days" {
  description = "Move objects to the ARCHIVE class this many days after they are written. null: never."
  type        = number
  default     = null

  validation {
    condition     = var.archive_after_days == null ? true : var.archive_after_days >= 1 && floor(var.archive_after_days) == var.archive_after_days
    error_message = "archive_after_days must be a whole number, at least 1, or null."
  }
}

variable "expire_after_days" {
  description = "Delete current objects this many days after they are written. null: never."
  type        = number
  default     = null

  validation {
    condition     = var.expire_after_days == null ? true : var.expire_after_days >= 1 && floor(var.expire_after_days) == var.expire_after_days
    error_message = "expire_after_days must be a whole number, at least 1, or null."
  }

  validation {
    condition     = var.expire_after_days == null || var.archive_after_days == null ? true : var.expire_after_days > var.archive_after_days
    error_message = "expire_after_days must be greater than archive_after_days, or objects would be deleted before they are archived."
  }
}
