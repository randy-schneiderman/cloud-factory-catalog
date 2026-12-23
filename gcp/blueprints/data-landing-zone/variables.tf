variable "context" {
  description = "Where the item runs, as the factory passes it."
  type        = any
}

variable "name" {
  description = "Name of this use, which keeps its resources apart from those of another use. Never change it later: a new name means new, empty resources."
  type        = string
  default     = "data"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,18}[a-z0-9]$", var.name))
    error_message = "name must be 2 to 20 lower-case letters, digits and hyphens, starting with a letter and not ending with a hyphen."
  }
}

variable "archive_after_days" {
  description = "Days after which files in landing storage move to an archive class."
  type        = number
  default     = 90

  validation {
    condition     = var.archive_after_days >= 30 && var.archive_after_days <= 3650 && floor(var.archive_after_days) == var.archive_after_days
    error_message = "archive_after_days must be a whole number from 30 to 3650."
  }
}
