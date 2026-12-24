variable "boundary" {
  description = "The app environment, and the account that `account` made for it."
  type = object({
    id       = string
    app      = string
    env      = string
    region   = string
    place    = string
    cloud_id = string
  })

  # Every ARN the policies protect is built from it.
  validation {
    condition     = can(regex("^[0-9]{12}$", var.boundary.cloud_id))
    error_message = "boundary.cloud_id must be the account ID that `account` returned: 12 digits."
  }
}

variable "deploy_subject" {
  description = "The one token subject that may sign in as the deploy identity."
  type        = string

  # It is compared letter by letter, so a wildcard would lock the pipeline out, not open it up.
  # AWS replaces a policy variable, though: $${...} would match something else than it says.
  validation {
    condition     = can(regex("^repo:[^*?$[:space:]]+$", var.deploy_subject))
    error_message = "deploy_subject must be one GitHub token subject in full, starting with repo:, without *, ?, $ or spaces."
  }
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

variable "log_destination" {
  description = "ARN of the S3 bucket the audit logs go to, with a prefix if wanted, or null when they stay in the account."
  type        = string

  validation {
    condition     = var.log_destination == null || can(regex("^arn:aws:s3:::[a-z0-9][a-z0-9.-]{1,61}[a-z0-9](/[A-Za-z0-9_.-]+)*$", var.log_destination))
    error_message = "log_destination must be the ARN of an S3 bucket, such as arn:aws:s3:::acme-audit-logs, or that with /<prefix>."
  }

  validation {
    condition     = var.log_destination != null || var.guardrails.audit_logs != "central"
    error_message = "log_destination is required when the guardrail audit_logs is central."
  }
}

# The provider's default_tags put these on every resource.
variable "tags" {
  description = "Tags of the boundary."
  type        = map(string)
}

# Not used here: the company shares its subnets with the account, and the deploy identity may join them.
variable "network" {
  description = "The network the request named, or null."
  type        = any
}

variable "state_bucket" {
  description = "Name of the bucket for the team's Terraform state."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", var.state_bucket))
    error_message = "state_bucket must be a bucket name: 3 to 63 lower-case letters, digits and hyphens."
  }
}
