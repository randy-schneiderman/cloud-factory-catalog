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
  description = "IAM statements of the role's own policy. All must have the same shape."
  type        = list(any)
  default     = []
}

variable "managed_policy_arns" {
  description = "ARNs of managed policies to attach."
  type        = list(string)
  default     = []
}
