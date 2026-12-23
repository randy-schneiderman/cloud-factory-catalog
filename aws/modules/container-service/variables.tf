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

variable "certificate_arn" {
  description = "ARN of an ACM certificate, in this account and region, for HTTPS. Without it, traffic to the load balancer is unencrypted HTTP."
  type        = string
  default     = null

  validation {
    condition     = var.certificate_arn == null || can(regex("^arn:aws:acm:[a-z0-9-]+:[0-9]{12}:certificate/[A-Za-z0-9-]+$", var.certificate_arn))
    error_message = "certificate_arn must be the ARN of an ACM certificate, such as arn:aws:acm:us-east-1:111122223333:certificate/<id>."
  }
}
