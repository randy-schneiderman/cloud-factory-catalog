variable "context" {
  description = "Where the service is created, as the factory passes it. Its network must be set."
  type        = any
}

variable "name" {
  description = "Name of the service within the boundary."
  type        = string
}

variable "image" {
  description = "Container image, with its registry and tag or digest."
  type        = string
}

variable "port" {
  description = "Port the container listens on."
  type        = number
}

variable "health_path" {
  description = "Path that answers when the container is healthy."
  type        = string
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
  description = "Environment variables of the container. Never a secret."
  type        = map(string)
}

variable "statements" {
  description = "IAM statements of what the container may do, as a list."
  type        = any

  validation {
    condition     = can(concat(var.statements, []))
    error_message = "statements must be a list of IAM statements."
  }
}

variable "security_group_ids" {
  description = "Further security groups for the container, beside its own."
  type        = list(string)
  default     = []
}
