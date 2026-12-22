variable "boundary" {
  description = "The app environment to make a project for. id becomes the project ID; email is not used on gcp."
  type = object({
    id          = string
    app         = string
    env         = string
    region      = string
    place       = string
    place_id    = string
    existing_id = optional(string)
    email       = optional(string)
  })

  # Google's rule for a project ID.
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.boundary.id))
    error_message = "boundary.id is the project ID: 6 to 30 lower-case letters, digits and hyphens, starting with a letter and not ending with a hyphen."
  }

  validation {
    condition     = can(regex("^folders/[0-9]+$", var.boundary.place_id))
    error_message = "boundary.place_id must be a folder, as folders/<number>."
  }

  validation {
    condition     = var.boundary.existing_id == null
    error_message = "boundary.existing_id is for azure only: on gcp the project is always created."
  }
}

variable "access" {
  description = "Who may read the project. group_id is a group's email."
  type = list(object({
    group_id = string
    role     = string
  }))

  validation {
    condition     = alltrue([for grant in var.access : contains(["reader", "auditor", "billing_reader"], grant.role)])
    error_message = "Each role in access must be reader, auditor or billing_reader."
  }

  validation {
    condition     = alltrue([for grant in var.access : can(regex("^[^:@[:space:]]+@[^:@[:space:]]+$", grant.group_id))])
    error_message = "Each group_id in access must be a group's email, such as orders@acme.example, without a prefix."
  }
}

variable "org" {
  description = "Where to build. Only billing_id, the billing account that pays for the project, is used."
  type = object({
    root_id    = string
    billing_id = string
    parent_id  = optional(string)
  })
}

variable "guardrails" {
  description = "The value of each guardrail, this boundary's exceptions already applied."
  type = object({
    allowed_regions    = list(string)
    public_ip          = string
    public_storage     = string
    identity_keys      = string
    encryption_at_rest = string
    audit_logs         = string
    required_tags      = list(string)
  })

  # Anything wider than a region, such as us, would also name a group of locations, and allow more.
  validation {
    condition     = length(var.guardrails.allowed_regions) > 0 && alltrue([for region in var.guardrails.allowed_regions : can(regex("^[a-z]+-[a-z]+[0-9]+$", region))])
    error_message = "guardrails.allowed_regions must hold at least one region, each such as us-east1. A country, a multi-region or a zone is not a region."
  }

  validation {
    condition     = alltrue([for value in [var.guardrails.public_ip, var.guardrails.public_storage, var.guardrails.identity_keys] : contains(["denied", "allowed"], value)])
    error_message = "guardrails.public_ip, public_storage and identity_keys must each be denied or allowed."
  }

  validation {
    condition     = contains(["required", "optional"], var.guardrails.encryption_at_rest)
    error_message = "guardrails.encryption_at_rest must be required or optional."
  }

  validation {
    condition     = contains(["central", "local"], var.guardrails.audit_logs)
    error_message = "guardrails.audit_logs must be central or local."
  }
}

variable "log_destination" {
  description = "Where audit logs go when guardrails.audit_logs is central, as storage.googleapis.com/<bucket>."
  type        = string
  default     = null

  validation {
    condition     = var.guardrails.audit_logs != "central" || var.log_destination != null
    error_message = "log_destination must be set when guardrails.audit_logs is central."
  }

  validation {
    condition     = var.log_destination == null || can(regex("^storage\\.googleapis\\.com/[a-z0-9][a-z0-9._-]*[a-z0-9]$", var.log_destination))
    error_message = "log_destination must be a Cloud Storage bucket, as storage.googleapis.com/<bucket>."
  }
}

variable "tags" {
  description = "The boundary's tags. The root's provider sets them as default labels, so they are not used here."
  type        = map(string)
}

variable "network" {
  description = "The Shared VPC network the project may use, and its subnets. Null for none."
  type = object({
    id      = string
    subnets = list(string)
  })
  default = null

  validation {
    condition     = var.network == null || can(regex("^projects/[^/]+/global/networks/[^/]+$", var.network.id))
    error_message = "network.id must be projects/<host project>/global/networks/<name>."
  }

  validation {
    condition     = var.network == null || try(length(var.network.subnets) > 0, false)
    error_message = "network.subnets is empty: name at least one subnet, or leave the network out."
  }

  # Access is granted on the host project, so a subnet of another one must not slip in.
  validation {
    condition = var.network == null || try(alltrue([for subnet in var.network.subnets :
      can(regex("^projects/[^/]+/regions/[^/]+/subnetworks/[^/]+$", subnet)) &&
    split("/", subnet)[1] == split("/", var.network.id)[1]]), false)
    error_message = "Each of network.subnets must be projects/<host project>/regions/<region>/subnetworks/<name>, in the project of network.id."
  }
}
