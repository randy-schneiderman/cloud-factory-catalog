variable "context" {
  description = "Where the item runs, as the factory passes it."
  type        = any
}

variable "name" {
  description = "The resource part of the service name."
  type        = string
}

variable "image" {
  description = "Container image, with its registry and tag or digest."
  type        = string

  validation {
    condition     = length(var.image) >= 1 && length(var.image) <= 512
    error_message = "image must be 1 to 512 characters long."
  }
}

variable "port" {
  description = "Port the app listens on."
  type        = number

  validation {
    condition     = var.port >= 1 && var.port <= 65535 && floor(var.port) == var.port
    error_message = "port must be a whole number from 1 to 65535."
  }
}

variable "health_path" {
  description = "Path that answers when the app is healthy."
  type        = string

  validation {
    condition     = can(regex("^/[A-Za-z0-9/_.-]*$", var.health_path))
    error_message = "health_path must start with / and hold only letters, digits, slashes, underscores, dots and hyphens."
  }
}

variable "size" {
  description = "small, medium or large."
  type        = string

  validation {
    condition     = contains(["small", "medium", "large"], var.size)
    error_message = "size must be small, medium or large."
  }
}

variable "variables" {
  description = "Environment variables the app receives. Never a secret."
  type        = map(string)
  default     = {}

  validation {
    condition     = length(setintersection(keys(var.variables), ["PORT", "K_SERVICE", "K_REVISION", "K_CONFIGURATION"])) == 0
    error_message = "Cloud Run sets PORT, K_SERVICE, K_REVISION and K_CONFIGURATION itself, so variables may not hold them. The app finds its port, from the setting port, in PORT."
  }
}

variable "service_account" {
  description = "Email of the service account the app runs as."
  type        = string

  validation {
    condition     = can(regex("@.+[.]iam[.]gserviceaccount[.]com$", var.service_account))
    error_message = "service_account must be the email of a service account made for this app, ending in .iam.gserviceaccount.com. The project's default accounts are refused."
  }
}

variable "subnet_id" {
  description = "Subnet that all of the app's traffic leaves through."
  type        = string

  validation {
    condition     = can(regex("^projects/[^/]+/regions/[^/]+/subnetworks/[^/]+$", var.subnet_id))
    error_message = "subnet_id must be projects/<host project>/regions/<region>/subnetworks/<name>."
  }
}

# Never allUsers, allAuthenticatedUsers or a whole domain: the API is for callers someone named.
variable "callers" {
  description = "Who may call this service, as IAM members. Nobody but the deploy identity by default."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for caller in var.callers : can(regex("^(serviceAccount:[a-z0-9-]+@[a-z0-9.-]+[.]gserviceaccount[.]com|(user|group):[a-z0-9._+'-]+@[a-z0-9-]+([.][a-z0-9-]+)+)$", caller))])
    error_message = "Each of callers must be serviceAccount:, group: or user: and an email, in lower case. allUsers, allAuthenticatedUsers and domain: are never allowed. Refused: ${join(", ", [for caller in var.callers : caller if !can(regex("^(serviceAccount:[a-z0-9-]+@[a-z0-9.-]+[.]gserviceaccount[.]com|(user|group):[a-z0-9._+'-]+@[a-z0-9-]+([.][a-z0-9-]+)+)$", caller))])}."
  }
}
