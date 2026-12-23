variable "context" {
  description = "Where the item runs, as the factory passes it. Its network must be set."
  type        = any
}

variable "name" {
  description = "The resource part of the names of the instance and its endpoint."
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
}

variable "client" {
  description = "The service account that signs in to the database."
  type        = object({ email = string })

  validation {
    condition     = can(regex("@.+[.]iam[.]gserviceaccount[.]com$", var.client.email))
    error_message = "client.email must be the email of a service account made for the app, ending in .iam.gserviceaccount.com."
  }
}

variable "subnet_id" {
  description = "Subnet that holds the database's address."
  type        = string

  validation {
    condition     = can(regex("^projects/[^/]+/regions/[^/]+/subnetworks/[^/]+$", var.subnet_id))
    error_message = "subnet_id must be projects/<host project>/regions/<region>/subnetworks/<name>."
  }
}

# Both can be created on any instance, so nothing needs to be set for them. One that needs a
# database flag gets it in main.tf when it is added here.
variable "extensions" {
  description = "Extensions the app will create. This checks that it can; it does not create them."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for extension in var.extensions : contains(["pg_trgm", "vector"], extension)])
    error_message = "extensions may hold pg_trgm and vector."
  }
}
