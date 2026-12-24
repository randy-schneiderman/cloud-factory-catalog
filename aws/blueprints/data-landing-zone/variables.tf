variable "context" {
  description = "Where the item runs, as the factory passes it."
  type        = any
}

variable "name" {
  description = "Name of this use, which keeps its resources apart from those of another use. Never change it later: the run fails, or what runs under the old name is removed."
  type        = string
  default     = "data"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,18}[a-z0-9]$", var.name))
    error_message = "name must be 2 to 20 lower-case letters, digits or hyphens, start with a letter and not end in a hyphen."
  }
}

variable "archive_after_days" {
  description = "Days after which files in landing storage move to an archive class."
  type        = number
  default     = 90
  nullable    = false

  validation {
    condition     = var.archive_after_days >= 30 && var.archive_after_days <= 3650 && floor(var.archive_after_days) == var.archive_after_days
    error_message = "archive_after_days must be a whole number from 30 to 3650."
  }
}

variable "ingest_identities" {
  description = "aws only: ARNs of IAM roles that add files to landing."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for arn in var.ingest_identities : can(regex("^arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9+=,.@_-]{1,64}$", arn)) && !can(regex("role/[Ff][Aa][Cc][Tt][Oo][Rr][Yy]", arn))])
    error_message = "Each of ingest_identities must be the ARN of an IAM role without a path, such as arn:aws:iam::111122223333:role/loader: no user, no wildcard, no role starting with factory and none under company/. Refused: ${join(", ", [for arn in var.ingest_identities : coalesce(arn, "null") if !(can(regex("^arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9+=,.@_-]{1,64}$", arn)) && !can(regex("role/[Ff][Aa][Cc][Tt][Oo][Rr][Yy]", arn)))])}."
  }

  validation {
    condition     = alltrue([for arn in var.ingest_identities : try(split(":", arn)[4] == var.context.boundary.cloud_id, false)])
    error_message = "Each of ingest_identities must be a role of this boundary's own account. Refused: ${join(", ", [for arn in var.ingest_identities : coalesce(arn, "null") if !try(split(":", arn)[4] == var.context.boundary.cloud_id, false)])}."
  }
}

variable "transform_identities" {
  description = "aws only: ARNs of IAM roles that read landing, write curated files and tables and run queries."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for arn in var.transform_identities : can(regex("^arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9+=,.@_-]{1,64}$", arn)) && !can(regex("role/[Ff][Aa][Cc][Tt][Oo][Rr][Yy]", arn))])
    error_message = "Each of transform_identities must be the ARN of an IAM role without a path, such as arn:aws:iam::111122223333:role/loader: no user, no wildcard, no role starting with factory and none under company/. Refused: ${join(", ", [for arn in var.transform_identities : coalesce(arn, "null") if !(can(regex("^arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9+=,.@_-]{1,64}$", arn)) && !can(regex("role/[Ff][Aa][Cc][Tt][Oo][Rr][Yy]", arn)))])}."
  }

  validation {
    condition     = alltrue([for arn in var.transform_identities : try(split(":", arn)[4] == var.context.boundary.cloud_id, false)])
    error_message = "Each of transform_identities must be a role of this boundary's own account. Refused: ${join(", ", [for arn in var.transform_identities : coalesce(arn, "null") if !try(split(":", arn)[4] == var.context.boundary.cloud_id, false)])}."
  }
}

variable "reader_identities" {
  description = "aws only: ARNs of IAM roles that read curated files and tables and run queries."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for arn in var.reader_identities : can(regex("^arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9+=,.@_-]{1,64}$", arn)) && !can(regex("role/[Ff][Aa][Cc][Tt][Oo][Rr][Yy]", arn))])
    error_message = "Each of reader_identities must be the ARN of an IAM role without a path, such as arn:aws:iam::111122223333:role/loader: no user, no wildcard, no role starting with factory and none under company/. Refused: ${join(", ", [for arn in var.reader_identities : coalesce(arn, "null") if !(can(regex("^arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9+=,.@_-]{1,64}$", arn)) && !can(regex("role/[Ff][Aa][Cc][Tt][Oo][Rr][Yy]", arn)))])}."
  }

  validation {
    condition     = alltrue([for arn in var.reader_identities : try(split(":", arn)[4] == var.context.boundary.cloud_id, false)])
    error_message = "Each of reader_identities must be a role of this boundary's own account. Refused: ${join(", ", [for arn in var.reader_identities : coalesce(arn, "null") if !try(split(":", arn)[4] == var.context.boundary.cloud_id, false)])}."
  }
}

variable "query_limit_gb" {
  description = "aws only: gigabytes one query may scan before it is stopped."
  type        = number
  default     = 100
  nullable    = false

  validation {
    condition     = var.query_limit_gb >= 1 && var.query_limit_gb <= 100000 && floor(var.query_limit_gb) == var.query_limit_gb
    error_message = "query_limit_gb must be a whole number from 1 to 100000."
  }
}
