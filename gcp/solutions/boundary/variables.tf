variable "boundary" {
  description = "The app environment to fill. cloud_id is its project ID, from account."
  type = object({
    id       = string
    app      = string
    env      = string
    region   = string
    place    = string
    cloud_id = string
  })

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.boundary.cloud_id))
    error_message = "boundary.cloud_id must be a project ID: 6 to 30 lower-case letters, digits and hyphens, starting with a letter and not ending with a hyphen."
  }

  validation {
    condition     = can(regex("^[a-z]+-[a-z]+[0-9]+$", var.boundary.region))
    error_message = "boundary.region must be a region, such as us-east1. The state is kept there."
  }
}

# The text ends up in a condition that Google evaluates, so nothing but the contract's form may pass.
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

  validation {
    condition     = try(length(join(":", regex("^repo:[^/]+/[^@]+@([0-9]+):environment:([^:]+):", var.deploy_subject))) <= 127, true)
    error_message = "The repository's ID and the environment's name in deploy_subject are too long: Google allows 127 characters for both and a colon."
  }
}

variable "guardrails" {
  description = "The value of each guardrail. Not used here: account applies them on gcp."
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
  description = "Where audit logs go. Not used here: account sets this up on gcp."
  type        = string
  default     = null
}

variable "tags" {
  description = "The boundary's tags. The root's provider sets them as default labels, so they are not used here."
  type        = map(string)
}

variable "network" {
  description = "The Shared VPC network whose subnets the deploy identity may use. Null for none."
  type = object({
    id      = string
    subnets = list(string)
  })
  default = null

  validation {
    condition     = var.network == null || can(regex("^projects/[^/]+/global/networks/[^/]+$", var.network.id))
    error_message = "network.id must be projects/<host project>/global/networks/<name>."
  }

  # Access is granted on the host project, so a subnet of another one must not slip in.
  validation {
    condition = var.network == null || try(alltrue([for subnet in var.network.subnets :
      can(regex("^projects/[^/]+/regions/[^/]+/subnetworks/[^/]+$", subnet)) &&
    split("/", subnet)[1] == split("/", var.network.id)[1]]), false)
    error_message = "Each of network.subnets must be projects/<host project>/regions/<region>/subnetworks/<name>, in the project of network.id."
  }
}

variable "state_bucket" {
  description = "The exact name of the team's state bucket."
  type        = string

  # It also ends up in a condition that Google evaluates.
  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9._-]{1,61}[a-z0-9]$", var.state_bucket))
    error_message = "state_bucket must be a bucket name: 3 to 63 lower-case letters, digits, hyphens, underscores and dots, starting and ending with a letter or digit."
  }
}
