variable "context" {
  description = "Where the item runs, as the factory passes it."
  type        = any
}

variable "name" {
  description = "Name of this use, which keeps its resources apart from those of another use. Never change it later: the run fails, or what runs under the old name is removed."
  type        = string
  default     = "docs"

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
}

variable "model" {
  description = "Name of the Azure OpenAI model that answers, and of its deployment. The region must offer it as a Standard deployment."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9._-]{0,62}[A-Za-z0-9]$", var.model))
    error_message = "model must be 2 to 64 letters, digits, dots, underscores and hyphens, starting and ending with a letter or digit."
  }
}

variable "model_version" {
  description = "Version of model, as Azure lists it. It never upgrades by itself."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9._-]{1,64}$", var.model_version))
    error_message = "model_version must be 1 to 64 letters, digits, dots, underscores and hyphens."
  }
}

variable "embedding_model" {
  description = "Name of the Azure OpenAI model that makes the embeddings, used in its version 1."
  type        = string
  default     = "text-embedding-3-large"

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9._-]{0,62}[A-Za-z0-9]$", var.embedding_model))
    error_message = "embedding_model must be 2 to 64 letters, digits, dots, underscores and hyphens, starting and ending with a letter or digit."
  }
}

variable "ingest_identities" {
  description = "Object (principal) IDs of the managed identities or service principals that read, add, replace and delete documents. Never a person or a group: Azure refuses them."
  type        = list(string)
  default     = []

  validation {
    condition = alltrue([for id in var.ingest_identities :
      can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", id))
    ])
    error_message = "ingest_identities takes object IDs of identities, in lower case, such as another item's service_identity."
  }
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
  description = "Name of the subnet for the private endpoints. Null: the network's first one."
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
