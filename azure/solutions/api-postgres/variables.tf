variable "context" {
  description = "Where the item runs, as the factory passes it."
  type        = any
}

variable "name" {
  description = "Name of this use, which keeps its resources apart from those of another use. Never change it later: the run fails, or what runs under the old name is removed."
  type        = string
  default     = "api"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,18}[a-z0-9]$", var.name))
    error_message = "name must be 2 to 20 lower-case letters, digits and hyphens, starting with a letter and not ending with a hyphen."
  }
}

variable "image" {
  description = "Container image of your app, with its registry and tag or digest."
  type        = string

  validation {
    condition     = length(var.image) >= 1 && length(var.image) <= 512
    error_message = "image must be 1 to 512 characters long."
  }
}

variable "registry" {
  description = "Resource ID of the Azure container registry that image is in. Null: the image can be pulled without signing in."
  type        = string
  default     = null

  validation {
    condition     = var.registry == null || can(regex("^/subscriptions/[0-9a-fA-F-]{36}/resourceGroups/[^/]+/providers/Microsoft[.]ContainerRegistry/registries/[A-Za-z0-9]{5,50}$", var.registry))
    error_message = "registry must be the resource ID of a container registry: /subscriptions/<id>/resourceGroups/<group>/providers/Microsoft.ContainerRegistry/registries/<name>."
  }
}

variable "port" {
  description = "Port your app listens on."
  type        = number
  default     = 8080

  validation {
    condition     = var.port >= 1 && var.port <= 65535 && floor(var.port) == var.port
    error_message = "port must be a whole number from 1 to 65535."
  }
}

variable "health_path" {
  description = "Path that answers when your app is healthy."
  type        = string
  default     = "/health"

  validation {
    condition     = can(regex("^/[A-Za-z0-9/_.-]*$", var.health_path))
    error_message = "health_path must start with / and hold only letters, digits, slashes, underscores, dots and hyphens."
  }
}

variable "variables" {
  description = "Environment variables your app receives; never put a secret here."
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for name in keys(var.variables) : can(regex("^[A-Z][A-Z0-9_]*$", name))])
    error_message = "Names in variables must be upper-case letters, digits and underscores, starting with a letter."
  }

  validation {
    condition = length(setintersection(keys(var.variables), [
      "DATABASE_HOST", "DATABASE_NAME", "DATABASE_USER", "DATABASE_AUTH", "DATABASE_SECRET",
      "DOCUMENTS_STORAGE", "MODEL", "SEARCH_ENDPOINT",
    ])) == 0
    error_message = "variables may not hold DATABASE_HOST, DATABASE_NAME, DATABASE_USER, DATABASE_AUTH, DATABASE_SECRET, DOCUMENTS_STORAGE, MODEL or SEARCH_ENDPOINT: the factory's items set these."
  }
}

variable "size" {
  description = "How big to make what this item runs."
  type        = string
  default     = "small"

  validation {
    condition     = contains(["small", "medium", "large"], var.size)
    error_message = "size must be small, medium or large."
  }

  # Azure offers no standby for the smallest database.
  validation {
    condition     = !(var.high_availability && var.size == "small")
    error_message = "high_availability needs size medium or large."
  }
}

variable "backup_days" {
  description = "How many days backups are kept."
  type        = number
  default     = 7

  validation {
    condition     = var.backup_days >= 7 && var.backup_days <= 35 && floor(var.backup_days) == var.backup_days
    error_message = "backup_days must be a whole number from 7 to 35."
  }
}

variable "high_availability" {
  description = "Whether the database has a standby that takes over if it fails."
  type        = bool
  default     = false
}

variable "app_subnet" {
  description = "Name of the subnet delegated to Microsoft.App/environments that this use has to itself."
  type        = string

  validation {
    condition     = contains([for subnet in try(var.context.network.subnets, []) : split("/", subnet)[10]], var.app_subnet)
    error_message = "app_subnet must be one of the network's subnets: ${join(", ", [for subnet in try(var.context.network.subnets, []) : split("/", subnet)[10]])}."
  }
}

variable "subnet" {
  description = "Name of the subnet for the database's private address. Null: the network's first one."
  type        = string
  default     = null

  validation {
    condition     = var.subnet == null || contains([for subnet in try(var.context.network.subnets, []) : split("/", subnet)[10]], coalesce(var.subnet, "-"))
    error_message = "subnet must be one of the network's subnets: ${join(", ", [for subnet in try(var.context.network.subnets, []) : split("/", subnet)[10]])}."
  }

  # A delegated subnet takes nothing but what it is delegated to.
  validation {
    condition     = try(coalesce(var.subnet, split("/", var.context.network.subnets[0])[10]), "") != var.app_subnet
    error_message = "subnet must not be the same as app_subnet, which takes nothing else. Without subnet, the network's first one is used: name another."
  }
}

variable "private_dns_zones" {
  description = "Resource IDs of the company's private DNS zones, by zone name. Empty: the company registers private endpoints itself."
  type        = map(string)
  default     = {}
}
