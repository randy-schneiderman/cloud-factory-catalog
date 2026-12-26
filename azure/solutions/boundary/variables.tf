variable "boundary" {
  description = "The app environment to fill. cloud_id is its subscription ID, from account."
  type = object({
    id       = string
    app      = string
    env      = string
    region   = string
    place    = string
    cloud_id = string
  })

  validation {
    condition     = can(regex("^[a-z]([a-z0-9-]*[a-z0-9])?$", var.boundary.id)) && length(var.boundary.id) <= 64
    error_message = "boundary.id must be at most 64 lower-case letters, digits and hyphens, starting with a letter and not ending with a hyphen."
  }

  validation {
    condition     = can(regex("^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$", var.boundary.cloud_id))
    error_message = "boundary.cloud_id must be a subscription ID, such as 99999999-0000-0000-0000-000000000001, with nothing before it."
  }

  validation {
    condition     = can(regex("^[a-z]+[0-9]*$", var.boundary.region))
    error_message = "boundary.region must be the short name of a region, such as eastus. The state is kept there."
  }
}

variable "deploy_subject" {
  description = "The one GitHub token subject that may deploy, with the owner's and the repository's numeric IDs."
  type        = string

  validation {
    condition     = can(regex("^repo:[A-Za-z0-9_.-]+@[0-9]+/[A-Za-z0-9_.-]+@[0-9]+:environment:[a-z]([a-z0-9-]*[a-z0-9])?:job_workflow_ref:[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/\\.github/workflows/[A-Za-z0-9_.-]+\\.ya?ml@refs/tags/v[0-9]+\\.[0-9]+\\.[0-9]+:runner_environment:github-hosted$", var.deploy_subject))
    error_message = "deploy_subject must be repo:<owner>@<id>/<repository>@<id>:environment:<env>:job_workflow_ref:<owner>/<repository>/.github/workflows/<file>.yml@refs/tags/v<x.y.z>:runner_environment:github-hosted, with nothing left open."
  }

  validation {
    condition     = strcontains(var.deploy_subject, ":environment:${var.boundary.env}:job_workflow_ref:")
    error_message = "deploy_subject must name this boundary's own environment, boundary.env."
  }
}

variable "guardrails" {
  description = "The value of each guardrail. account applies them on azure: here only audit_logs is read."
  type = object({
    allowed_regions    = list(string)
    public_ip          = string
    public_storage     = string
    identity_keys      = string
    encryption_at_rest = string
    audit_logs         = string
    required_tags      = list(string)
  })
}

variable "log_destination" {
  description = "The storage account that audit logs go to when guardrails.audit_logs is central, as its full resource ID."
  type        = string
  default     = null

  validation {
    condition     = var.guardrails.audit_logs != "central" || var.log_destination != null
    error_message = "log_destination must be set when guardrails.audit_logs is central."
  }

  validation {
    condition     = var.log_destination == null || can(regex("^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.Storage/storageAccounts/[a-z0-9]{3,24}$", var.log_destination))
    error_message = "log_destination must be a storage account, as /subscriptions/<id>/resourceGroups/<group>/providers/Microsoft.Storage/storageAccounts/<name>."
  }
}

variable "tags" {
  description = "The boundary's tags, set when the group, the state and the identity are made."
  type        = map(string)
}

variable "network" {
  description = "The company's network in this subscription. Null for none. The deploy identity may join any subnet of the subscription, so it is only checked."
  type = object({
    id      = string
    subnets = list(string)
  })
  default = null

  # A machine's network interface has to be in the same subscription as its network.
  validation {
    condition     = var.network == null || can(regex("^/subscriptions/${lower(var.boundary.cloud_id)}/resourcegroups/[^/]+/providers/microsoft.network/virtualnetworks/[^/]+$", lower(var.network.id)))
    error_message = "network.id must be a virtual network in the boundary's own subscription, as /subscriptions/<cloud_id>/resourceGroups/<group>/providers/Microsoft.Network/virtualNetworks/<name>."
  }

  validation {
    condition     = var.network == null || try(alltrue([for subnet in var.network.subnets : startswith(lower(subnet), "${lower(var.network.id)}/subnets/")]), false)
    error_message = "Each of network.subnets must be <network.id>/subnets/<name>."
  }
}

variable "state_bucket" {
  description = "The exact name of the storage account for the team's state."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]{3,24}$", var.state_bucket))
    error_message = "state_bucket must be a storage account's name: 3 to 24 lower-case letters and digits."
  }
}
