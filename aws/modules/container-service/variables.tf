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
  description = "ARN of an ACM certificate, in this account and region, for HTTPS; needs hostname. Without it, traffic to the load balancer is unencrypted HTTP."
  type        = string
  default     = null

  validation {
    condition     = var.certificate_arn == null || can(regex("^arn:aws:acm:[a-z0-9-]+:[0-9]{12}:certificate/[A-Za-z0-9-]+$", var.certificate_arn))
    error_message = "certificate_arn must be the ARN of an ACM certificate, such as arn:aws:acm:us-east-1:111122223333:certificate/<id>."
  }
}

variable "hostname" {
  description = "DNS name that the certificate covers; needs certificate_arn. The network or DNS team points it at the load balancer."
  type        = string
  default     = null

  validation {
    condition     = var.hostname == null || (can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?[.])+[a-z]([a-z0-9-]{0,61}[a-z0-9])?$", var.hostname)) && try(length(var.hostname), 0) <= 253)
    error_message = "hostname must be a full DNS name in lower case, such as orders.acme.example, with no wildcard."
  }
}

variable "client_cidrs" {
  description = "Private IPv4 ranges that may call, beside the network's own subnets."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for cidr in var.client_cidrs : can(regex("^(10[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/([89]|[12][0-9]|3[0-2])|172[.](1[6-9]|2[0-9]|3[01])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/(1[2-9]|2[0-9]|3[0-2])|192[.]168[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/(1[6-9]|2[0-9]|3[0-2])|100[.](6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/(1[0-9]|2[0-9]|3[0-2]))$", cidr))])
    error_message = "Each of client_cidrs must be an IPv4 range inside 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16 or 100.64.0.0/10, such as 10.20.0.0/16. Refused: ${join(", ", [for cidr in var.client_cidrs : coalesce(cidr, "null") if !can(regex("^(10[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/([89]|[12][0-9]|3[0-2])|172[.](1[6-9]|2[0-9]|3[01])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/(1[2-9]|2[0-9]|3[0-2])|192[.]168[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/(1[6-9]|2[0-9]|3[0-2])|100[.](6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/(1[0-9]|2[0-9]|3[0-2]))$", cidr))])}."
  }
}
