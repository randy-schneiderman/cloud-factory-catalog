variable "context" {
  description = "Where the item runs, as the factory passes it."
  type        = any

  validation {
    condition = length([for subnet in try(var.context.network.subnets, []) : subnet
    if split("/", subnet)[3] == var.context.boundary.region]) > 0
    error_message = "context.network must have a subnet in the boundary's region, for the app's traffic and the database's address."
  }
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

  # Another location could send prompts out of the allowed regions.
  validation {
    condition     = length(setintersection(keys(var.variables), ["EMBEDDING_MODEL", "GOOGLE_CLOUD_LOCATION", "GOOGLE_CLOUD_PROJECT"])) == 0
    error_message = "variables may not hold EMBEDDING_MODEL, GOOGLE_CLOUD_LOCATION or GOOGLE_CLOUD_PROJECT: this item sets these, the location to the boundary's region."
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
  description = "ID of the Vertex AI model that answers. The boundary's region must serve it."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9.@-]{1,128}$", var.model))
    error_message = "model must be a model ID alone, 1 to 128 lower-case letters, digits, dots, hyphens and @, without publishers/ or a location."
  }
}

variable "embedding_model" {
  description = "ID of the Vertex AI model that makes the search index. The boundary's region must serve it."
  type        = string
  default     = "gemini-embedding-001"

  validation {
    condition     = can(regex("^[a-z0-9.@-]{1,128}$", var.embedding_model))
    error_message = "embedding_model must be a model ID alone, 1 to 128 lower-case letters, digits, dots, hyphens and @, without publishers/ or a location."
  }
}

# Services only: no person gets write access.
variable "ingest_identities" {
  description = "Which services may read, add, replace and delete documents, as IAM members. Nobody but the deploy identity by default."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for identity in var.ingest_identities : can(regex("^serviceAccount:[a-z0-9-]+@[a-z0-9.-]+[.]gserviceaccount[.]com$", identity))])
    error_message = "Each of ingest_identities must be serviceAccount: and the email of a service account, in lower case. People and groups get no write access. Refused: ${join(", ", [for identity in var.ingest_identities : identity if !can(regex("^serviceAccount:[a-z0-9-]+@[a-z0-9.-]+[.]gserviceaccount[.]com$", identity))])}."
  }
}

variable "subnet" {
  description = "Name of the subnet to use. Null: the network's first one in the boundary's region."
  type        = string
  default     = null

  validation {
    condition = var.subnet == null || contains([for subnet in try(var.context.network.subnets, []) : split("/", subnet)[5]
    if split("/", subnet)[3] == var.context.boundary.region], coalesce(var.subnet, "-"))
    error_message = "subnet must be one of the network's subnets in the boundary's region: ${join(", ", [for subnet in try(var.context.network.subnets, []) : split("/", subnet)[5] if split("/", subnet)[3] == var.context.boundary.region])}."
  }
}

# Never allUsers, allAuthenticatedUsers or a whole domain: the app is for callers someone named.
variable "callers" {
  description = "Who may call the app, as IAM members. Nobody but the deploy identity by default."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for caller in var.callers : can(regex("^(serviceAccount:[a-z0-9-]+@[a-z0-9.-]+[.]gserviceaccount[.]com|(user|group):[a-z0-9._+'-]+@[a-z0-9-]+([.][a-z0-9-]+)+)$", caller))])
    error_message = "Each of callers must be serviceAccount:, group: or user: and an email, in lower case. allUsers, allAuthenticatedUsers and domain: are never allowed. Refused: ${join(", ", [for caller in var.callers : caller if !can(regex("^(serviceAccount:[a-z0-9-]+@[a-z0-9.-]+[.]gserviceaccount[.]com|(user|group):[a-z0-9._+'-]+@[a-z0-9-]+([.][a-z0-9-]+)+)$", caller))])}."
  }
}
