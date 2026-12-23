variable "boundary" {
  description = "The app environment to make a subscription for. id becomes its name, place_id is its management group. existing_id is a subscription someone else made, to be used instead of a new one. email is not used on azure."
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

  validation {
    condition     = can(regex("^[a-z]([a-z0-9-]*[a-z0-9])?$", var.boundary.id)) && length(var.boundary.id) <= 64
    error_message = "boundary.id is the subscription's name: at most 64 lower-case letters, digits and hyphens, starting with a letter and not ending with a hyphen."
  }

  validation {
    condition     = can(regex("^/providers/Microsoft\\.Management/managementGroups/[A-Za-z0-9_().-]+$", var.boundary.place_id))
    error_message = "boundary.place_id must be a management group, as /providers/Microsoft.Management/managementGroups/<name>."
  }

  validation {
    condition     = var.boundary.existing_id == null || can(regex("^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$", var.boundary.existing_id))
    error_message = "boundary.existing_id must be a subscription ID, such as 99999999-0000-0000-0000-000000000001, with nothing before it, or null."
  }
}

variable "access" {
  description = "Who may read the subscription. group_id is the object ID of an Entra group."
  type = list(object({
    group_id = string
    role     = string
  }))

  validation {
    condition     = alltrue([for grant in var.access : contains(["reader", "auditor", "billing_reader"], grant.role)])
    error_message = "Each role in access must be reader, auditor or billing_reader."
  }

  validation {
    condition     = alltrue([for grant in var.access : can(regex("^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$", grant.group_id))])
    error_message = "Each group_id in access must be the object ID of an Entra group."
  }
}

variable "org" {
  description = "Where to build. Only billing_id, the billing scope that pays for a new subscription, is used."
  type = object({
    root_id    = string
    billing_id = string
    parent_id  = optional(string)
  })

  # The two kinds of agreement under which a subscription can be made this way.
  validation {
    condition     = var.boundary.existing_id != null || can(regex("^/providers/Microsoft\\.Billing/billingAccounts/[^/]+/(enrollmentAccounts/[^/]+|billingProfiles/[^/]+/invoiceSections/[^/]+)$", var.org.billing_id))
    error_message = "org.billing_id is not a billing scope that can pay for a new subscription. It must be /providers/Microsoft.Billing/billingAccounts/<id>/enrollmentAccounts/<id> or .../billingProfiles/<id>/invoiceSections/<id>. Without one, supply a subscription with existing_id."
  }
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

  # What Azure calls global is allowed by the policies anyway: it is no region to keep data in.
  validation {
    condition     = length(var.guardrails.allowed_regions) > 0 && alltrue([for region in var.guardrails.allowed_regions : can(regex("^[a-z]+[0-9]*$", region)) && region != "global"])
    error_message = "guardrails.allowed_regions must hold at least one region, each by its short name, such as eastus. global is not a region."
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

  validation {
    condition     = alltrue([for tag in var.guardrails.required_tags : can(regex("^[^<>%&\\\\?/]+$", tag))])
    error_message = "A tag in guardrails.required_tags may not be empty or hold any of < > % & \\ ? /, which Azure refuses in a tag's name."
  }

  validation {
    condition     = length(distinct([for tag in var.guardrails.required_tags : lower(tag)])) == length(var.guardrails.required_tags)
    error_message = "guardrails.required_tags names a tag twice. Azure does not tell tag names apart by their case."
  }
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
  description = "The boundary's tags. A new subscription gets them; a supplied one is left as it is."
  type        = map(string)
}

variable "network" {
  description = "Not used: on azure the network is already inside the subscription."
  type = object({
    id      = string
    subnets = list(string)
  })
  default = null
}
