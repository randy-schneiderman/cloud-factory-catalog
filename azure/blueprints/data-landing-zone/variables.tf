variable "context" {
  description = "Where the item runs, as the factory passes it."
  type        = any

  validation {
    condition     = length(try(var.context.network.subnets, [])) > 0
    error_message = "context.network must have a subnet, for the private endpoints."
  }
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
  description = "Object IDs of managed identities or service principals that read, write and delete files in landing."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for id in var.ingest_identities : can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", id))])
    error_message = "ingest_identities takes object IDs in lower case, such as 11111111-2222-3333-4444-555555555555."
  }
}

variable "transform_identities" {
  description = "Object IDs of managed identities or service principals that read landing and write curated files."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for id in var.transform_identities : can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", id))])
    error_message = "transform_identities takes object IDs in lower case, such as 11111111-2222-3333-4444-555555555555."
  }
}

variable "reader_identities" {
  description = "Object IDs of identities or groups that read curated files."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for id in var.reader_identities : can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", id))])
    error_message = "reader_identities takes object IDs in lower case, such as 11111111-2222-3333-4444-555555555555."
  }
}

variable "sql_admin" {
  description = "Object ID of the managed identity or service principal that administers the SQL endpoint and lets others query. A person or group is refused. It can let anyone read all the files here."
  type        = string
  default     = null

  validation {
    condition     = var.sql_admin == null || can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.sql_admin))
    error_message = "sql_admin takes one object ID in lower case, such as 11111111-2222-3333-4444-555555555555."
  }
}

variable "subnet" {
  description = "Name of the subnet for the private endpoints. Null: the network's first one."
  type        = string
  default     = null

  validation {
    condition     = var.subnet == null || contains([for subnet in try(var.context.network.subnets, []) : split("/", subnet)[10]], coalesce(var.subnet, "-"))
    error_message = "subnet must be one of the network's subnets: ${join(", ", [for subnet in try(var.context.network.subnets, []) : split("/", subnet)[10]])}."
  }
}

variable "private_dns_zones" {
  description = "Private DNS zones by name, as resource IDs. Leave it empty if your company registers private endpoints itself."
  type        = map(string)
  default     = {}
}
