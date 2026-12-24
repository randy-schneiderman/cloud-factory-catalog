variable "context" {
  description = "Where the role is created, as the factory passes it."
  type        = any
}

variable "name" {
  description = "Name of the role within the boundary."
  type        = string
}

variable "services" {
  description = "AWS service principals that may assume the role, such as ecs-tasks.amazonaws.com."
  type        = list(string)

  validation {
    condition     = length(var.services) > 0
    error_message = "services must name at least one AWS service."
  }
}

variable "statements" {
  description = "IAM statements of the role's own policy, as a list."
  type        = any
  default     = []

  # concat takes lists only, and lets each statement keep its own shape.
  validation {
    condition     = can(concat(var.statements, []))
    error_message = "statements must be a list of IAM statements."
  }
}

variable "managed_policy_arns" {
  description = "ARNs of managed policies to attach."
  type        = list(string)
  default     = []
}
