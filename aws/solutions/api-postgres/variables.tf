variable "context" {
  description = "Where the solution runs, as the factory passes it."
  type        = any
}

variable "name" {
  description = "Name of this use, which keeps its resources apart from those of another use. Never change it later: the run fails, or what runs under the old name is removed."
  type        = string
  default     = "api"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,18}[a-z0-9]$", var.name))
    error_message = "name must be 2 to 20 lower-case letters, digits or hyphens, start with a letter and not end in a hyphen."
  }
}

variable "image" {
  description = "Container image of your app, with its registry and tag or digest."
  type        = string
  nullable    = false

  validation {
    condition     = length(var.image) >= 1 && length(var.image) <= 512
    error_message = "image must be 1 to 512 characters."
  }
}

variable "port" {
  description = "Port your app listens on."
  type        = number
  default     = 8080
  nullable    = false

  validation {
    condition     = var.port >= 1 && var.port <= 65535 && floor(var.port) == var.port
    error_message = "port must be a whole number from 1 to 65535."
  }
}

variable "health_path" {
  description = "Path that answers when your app is healthy."
  type        = string
  default     = "/health"
  nullable    = false

  validation {
    condition     = can(regex("^/[A-Za-z0-9/_.-]*$", var.health_path))
    error_message = "health_path must start with / and hold only letters, digits, /, _, . and -."
  }
}

variable "variables" {
  description = "Environment variables your app receives; never put a secret here."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for name, value in var.variables : can(regex("^[A-Z][A-Z0-9_]*$", name)) && value != null])
    error_message = "Each name in variables must be upper-case letters, digits and underscores, starting with a letter, and each must have a value."
  }

  validation {
    condition = length(setintersection(keys(var.variables), [
      "DATABASE_HOST",
      "DATABASE_NAME",
      "DATABASE_USER",
      "DATABASE_AUTH",
      "DATABASE_SECRET",
      "DOCUMENTS_STORAGE",
      "MODEL",
      "SEARCH_ENDPOINT",
    ])) == 0
    error_message = "variables must not set DATABASE_HOST, DATABASE_NAME, DATABASE_USER, DATABASE_AUTH, DATABASE_SECRET, DOCUMENTS_STORAGE, MODEL or SEARCH_ENDPOINT: the factory sets those."
  }
}

variable "size" {
  description = "How big to make what this item runs."
  type        = string
  default     = "small"
  nullable    = false

  validation {
    condition     = contains(["small", "medium", "large"], var.size)
    error_message = "size must be small, medium or large."
  }
}

variable "backup_days" {
  description = "How many days backups are kept."
  type        = number
  default     = 7
  nullable    = false

  validation {
    condition     = var.backup_days >= 7 && var.backup_days <= 35 && floor(var.backup_days) == var.backup_days
    error_message = "backup_days must be a whole number from 7 to 35."
  }
}

variable "high_availability" {
  description = "Whether the database has a standby that takes over if it fails."
  type        = bool
  default     = false
  nullable    = false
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
