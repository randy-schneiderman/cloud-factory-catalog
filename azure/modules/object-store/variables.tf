variable "context" {
  description = "Where the module runs: `boundary`, `naming`, `tags`, `network` and `guardrails`."
  type        = any
}

variable "resource_group" {
  description = "Name of the resource group to create it in."
  type        = string
}

variable "name" {
  description = "Short name of the store, such as `data`. The account name is made from it, the naming pattern and the subscription."
  type        = string
}

variable "containers" {
  description = "Names of the private containers to create."
  type        = list(string)
}

variable "data_lake" {
  description = "Make it Data Lake Storage Gen2, which allows no blob versioning."
  type        = bool
  default     = false
}

variable "archive_after_days" {
  description = "Move blobs to the archive tier this many days after their last change. Null keeps them where they are."
  type        = number
  default     = null

  validation {
    condition     = var.archive_after_days == null ? true : var.archive_after_days >= 1 && floor(var.archive_after_days) == var.archive_after_days
    error_message = "archive_after_days must be a whole number of at least 1."
  }
}

variable "archive_containers" {
  description = "Archive only the blobs of these containers. Null archives those of every container."
  type        = list(string)
  default     = null

  validation {
    condition     = var.archive_containers == null ? true : length(var.archive_containers) > 0
    error_message = "archive_containers must name a container, or be left out."
  }
}

variable "public_access" {
  description = "Whether the account can be reached from outside the company network, with a sign-in. When off, give it private endpoints."
  type        = bool
  default     = true
}

variable "expire_after_days" {
  description = "Delete current blobs this many days after their last change. Null keeps them."
  type        = number
  default     = null

  validation {
    condition     = var.expire_after_days == null ? true : var.expire_after_days >= 1 && floor(var.expire_after_days) == var.expire_after_days
    error_message = "expire_after_days must be a whole number of at least 1."
  }

  validation {
    condition     = var.expire_after_days == null || var.archive_after_days == null ? true : var.expire_after_days > var.archive_after_days
    error_message = "expire_after_days must be greater than archive_after_days."
  }
}
