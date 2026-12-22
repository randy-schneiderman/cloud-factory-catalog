variable "context" {
  description = "Where the bucket is created, as the factory passes it."
  type        = any
}

variable "name" {
  description = "Name of the bucket within the boundary: letters, digits and hyphens."
  type        = string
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
