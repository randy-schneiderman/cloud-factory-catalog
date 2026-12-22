variable "boundary" {
  description = "The app environment this account is for."
  type = object({
    id          = string
    app         = string
    env         = string
    region      = string
    place       = string
    place_id    = string
    existing_id = optional(string)
    email       = string
  })

  validation {
    condition     = length(var.boundary.id) <= 50
    error_message = "boundary.id is the account's name, which takes at most 50 characters."
  }

  validation {
    condition     = var.boundary.email != null
    error_message = "boundary.email is required: every AWS account needs an email address of its own. Set org.account_email in the company spec."
  }

  validation {
    condition     = var.boundary.existing_id == null
    error_message = "boundary.existing_id is for azure only: on aws the factory creates the account."
  }
}

variable "access" {
  description = "Who may read the account: Identity Center group IDs, each with a role."
  type        = list(object({ group_id = string, role = string }))

  validation {
    condition     = alltrue([for grant in var.access : contains(["reader", "auditor", "billing_reader"], grant.role)])
    error_message = "A role in access must be reader, auditor or billing_reader."
  }
}

# Not used here: the account is placed by boundary.place_id.
variable "org" {
  description = "The organization root, the management account and, if set, the OU the factory builds under."
  type = object({
    root_id    = string
    billing_id = string
    parent_id  = optional(string)
  })
}

variable "guardrails" {
  description = "Value of each guardrail, with this boundary's exceptions applied."
  type = object({
    allowed_regions    = list(string)
    public_ip          = string
    public_storage     = string
    identity_keys      = string
    encryption_at_rest = string
    audit_logs         = string
    required_tags      = list(string)
  })

  # The policy compares regions as they stand, so a pattern or a typing error would deny everything.
  validation {
    condition = length(var.guardrails.allowed_regions) > 0 && alltrue([
      for region in var.guardrails.allowed_regions : can(regex("^[a-z]{2,4}(-[a-z]+)+-[0-9]+$", region))
    ])
    error_message = "allowed_regions must name at least one region, each in full, such as us-east-1."
  }

  # A misspelled value must not quietly lift a guardrail.
  validation {
    condition = (
      contains(["denied", "allowed"], var.guardrails.public_ip) &&
      contains(["denied", "allowed"], var.guardrails.public_storage) &&
      contains(["denied", "allowed"], var.guardrails.identity_keys) &&
      contains(["required", "optional"], var.guardrails.encryption_at_rest) &&
      contains(["central", "local"], var.guardrails.audit_logs)
    )
    error_message = "public_ip, public_storage and identity_keys must be denied or allowed, encryption_at_rest required or optional, and audit_logs central or local."
  }
}

# Not used here: `boundary` creates the trail that writes there.
variable "log_destination" {
  description = "Where the audit logs go, or null when they stay in the account."
  type        = string
}

# The provider's default_tags put these on every resource.
variable "tags" {
  description = "Tags of the boundary."
  type        = map(string)
}

# Not used here: the company shares its subnets with the OU, so there is nothing to attach.
variable "network" {
  description = "The network the request named, or null."
  type        = any
}
