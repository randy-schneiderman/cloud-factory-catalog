variable "context" {
  description = "Where the item runs, as the factory passes it."
  type        = any
}

variable "name" {
  description = "Name of this use, which keeps its resources apart from those of another use. Never change it later: the run fails, or what runs under the old name is removed."
  type        = string
  default     = "cluster"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,18}[a-z0-9]$", var.name))
    error_message = "name must be 2 to 20 lower-case letters, digits and hyphens, starting with a letter and not ending with a hyphen."
  }
}

variable "namespace" {
  description = "Kubernetes namespace of the workload that gets the cloud identity. Not one of Kubernetes itself (kube-)."
  type        = string
  default     = "default"

  validation {
    condition     = !startswith(var.namespace, "kube-") && can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", var.namespace))
    error_message = "namespace must be 1 to 63 lower-case letters, digits and hyphens, starting and ending with a letter or digit, and not start with kube-."
  }
}

variable "service_account" {
  description = "Kubernetes service account of the workload that gets the cloud identity."
  type        = string
  default     = "app"

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", var.service_account))
    error_message = "service_account must be 1 to 63 lower-case letters, digits and hyphens, starting and ending with a letter or digit."
  }
}

variable "subnet" {
  description = "Name of the subnet for the cluster. Null: the network's first one."
  type        = string
  default     = null

  validation {
    condition     = var.subnet == null || contains([for subnet in try(var.context.network.subnets, []) : split("/", subnet)[10]], coalesce(var.subnet, "-"))
    error_message = "subnet must be one of the network's subnets: ${join(", ", [for subnet in try(var.context.network.subnets, []) : split("/", subnet)[10]])}."
  }
}

variable "kubernetes_version" {
  description = "Kubernetes version to stay on, such as 1.34. Null: Azure picks one and moves the cluster on by itself."
  type        = string
  default     = null

  validation {
    condition     = var.kubernetes_version == null || can(regex("^1\\.[0-9]{2}$", var.kubernetes_version))
    error_message = "kubernetes_version must be a minor version with two digits after the dot, such as 1.34."
  }
}

variable "deployers" {
  description = "Object (principal) IDs of the managed identities or service principals that may deploy into namespace, never of people or groups. Each once."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for id in var.deployers : can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", id))])
    error_message = "Each of deployers must be the object (principal) ID of a managed identity or service principal, such as 88888888-8888-8888-8888-888888888888, not a name."
  }

  # Azure refuses the same grant twice, and an ID is the same in either case.
  validation {
    condition     = length(distinct([for id in var.deployers : lower(id)])) == length(var.deployers)
    error_message = "deployers must name each identity once."
  }
}
