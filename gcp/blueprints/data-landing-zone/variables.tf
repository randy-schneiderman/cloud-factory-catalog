variable "context" {
  description = "Where the item runs, as the factory passes it."
  type        = any
}

variable "name" {
  description = "Name of this use, which keeps its resources apart from those of another use. Never change it later: the run fails, or what runs under the old name is removed."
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

variable "ingest_identities" {
  description = "Service accounts that add files to landing, as IAM members."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for member in var.ingest_identities : can(regex("^serviceAccount:[a-z0-9-]+@[a-z0-9.-]+[.]gserviceaccount[.]com$", member))])
    error_message = "Each of ingest_identities must be serviceAccount: and a service account's email, in lower case: no person gets write access."
  }
}

variable "transform_identities" {
  description = "Service accounts that read landing, write curated files and tables and run jobs, as IAM members."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for member in var.transform_identities : can(regex("^serviceAccount:[a-z0-9-]+@[a-z0-9.-]+[.]gserviceaccount[.]com$", member))])
    error_message = "Each of transform_identities must be serviceAccount: and a service account's email, in lower case: no person gets write access."
  }
}

# Never allUsers, allAuthenticatedUsers or a whole domain: the data is for those someone named.
variable "reader_identities" {
  description = "Who reads curated files and tables and runs jobs, as IAM members."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for member in var.reader_identities : can(regex("^(serviceAccount:[a-z0-9-]+@[a-z0-9.-]+[.]gserviceaccount[.]com|(user|group):[a-z0-9._+'-]+@[a-z0-9-]+([.][a-z0-9-]+)+)$", member))])
    error_message = "Each of reader_identities must be serviceAccount:, group: or user: and an email, in lower case. allUsers, allAuthenticatedUsers and domain: are never allowed."
  }
}
