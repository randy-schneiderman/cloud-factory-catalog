variable "context" {
  description = "Where the module runs: `boundary`, `naming`, `tags`, `network` and `guardrails`."
  type        = any
}

variable "resource_group" {
  description = "Name of the resource group to create it in."
  type        = string
}

variable "name" {
  description = "The resource part of the names."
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
    condition     = alltrue([for name in keys(var.variables) : !can(regex("^(CONTAINER_APP_.*|IDENTITY_ENDPOINT|IDENTITY_HEADER)$", name))])
    error_message = "Container Apps sets IDENTITY_ENDPOINT, IDENTITY_HEADER and every name that starts with CONTAINER_APP_ itself, so variables may not hold them."
  }
}

variable "identity_id" {
  description = "Resource ID of the managed identity the app runs as."
  type        = string

  validation {
    condition     = can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft[.]ManagedIdentity/userAssignedIdentities/[^/]+$", var.identity_id))
    error_message = "identity_id must be the resource ID of a user-assigned managed identity."
  }
}

variable "registry_server" {
  description = "Host name of the Azure container registry the image comes from, which the app signs in to as its identity. Null: the image can be pulled without signing in."
  type        = string
  default     = null

  validation {
    condition     = var.registry_server == null || can(regex("^[a-z0-9-]+[.]azurecr[.]io$", var.registry_server))
    error_message = "registry_server must be the host name of an Azure container registry, such as acme.azurecr.io."
  }
}

variable "app_subnet_id" {
  description = "Subnet delegated to Microsoft.App/environments, which nothing else uses."
  type        = string

  validation {
    condition     = can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft[.]Network/virtualNetworks/[^/]+/subnets/[^/]+$", var.app_subnet_id))
    error_message = "app_subnet_id must be the resource ID of a subnet."
  }
}

variable "network_id" {
  description = "The company's network, in which the app's address is looked up."
  type        = string

  validation {
    condition     = can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft[.]Network/virtualNetworks/[^/]+$", var.network_id))
    error_message = "network_id must be the resource ID of a virtual network."
  }
}
