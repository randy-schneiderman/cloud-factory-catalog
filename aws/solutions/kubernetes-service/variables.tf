variable "context" {
  description = "Where the solution runs, as the factory passes it."
  type        = any
}

variable "name" {
  description = "Name of this use, which keeps its resources apart from those of another use. Never change it later: the run fails, or what runs under the old name is removed."
  type        = string
  default     = "cluster"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,18}[a-z0-9]$", var.name))
    error_message = "name must be 2 to 20 lower-case letters, digits or hyphens, start with a letter and not end in a hyphen."
  }
}

variable "namespace" {
  description = "Kubernetes namespace of the workload that gets the cloud identity. Not one of Kubernetes itself (kube-)."
  type        = string
  default     = "default"
  nullable    = false

  validation {
    condition     = !startswith(var.namespace, "kube-") && can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", var.namespace))
    error_message = "namespace must be 1 to 63 lower-case letters, digits or hyphens, not starting or ending with a hyphen, and not start with kube-."
  }
}

variable "service_account" {
  description = "Kubernetes service account of the workload that gets the cloud identity."
  type        = string
  default     = "app"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", var.service_account))
    error_message = "service_account must be 1 to 63 lower-case letters, digits or hyphens, not starting or ending with a hyphen."
  }
}

variable "kubernetes_version" {
  description = "Kubernetes version, such as 1.36. Raise it one minor version at a time. Without it, AWS picks its default for a new cluster and later runs leave the version alone."
  type        = string
  default     = null

  validation {
    condition     = var.kubernetes_version == null || can(regex("^1\\.[0-9]{2}$", var.kubernetes_version))
    error_message = "kubernetes_version must be 1. and two digits, such as 1.36, with no patch version."
  }
}

variable "api_clients" {
  description = "Private IPv4 ranges that may reach the cluster's API, such as that of your deploy runners. Without any, only the cluster itself can."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for cidr in var.api_clients : can(regex("^(10[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/([89]|[12][0-9]|3[0-2])|172[.](1[6-9]|2[0-9]|3[01])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/(1[2-9]|2[0-9]|3[0-2])|192[.]168[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/(1[6-9]|2[0-9]|3[0-2])|100[.](6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/(1[0-9]|2[0-9]|3[0-2]))$", cidr))])
    error_message = "Each of api_clients must be an IPv4 range inside 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16 or 100.64.0.0/10, such as 10.20.0.0/16. Refused: ${join(", ", [for cidr in var.api_clients : coalesce(cidr, "null") if !can(regex("^(10[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/([89]|[12][0-9]|3[0-2])|172[.](1[6-9]|2[0-9]|3[01])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/(1[2-9]|2[0-9]|3[0-2])|192[.]168[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/(1[6-9]|2[0-9]|3[0-2])|100[.](6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])[.](25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/(1[0-9]|2[0-9]|3[0-2]))$", cidr))])}."
  }
}

variable "deployers" {
  description = "ARNs of the IAM roles, in this account, that may deploy into the workload's namespace, such as a runner's. Never people. A deployer can run pods as the workload. Without any, nobody can deploy."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for arn in var.deployers : can(regex("^arn:aws:iam::[0-9]{12}:role/([A-Za-z0-9_+=,.@-]+/)*[A-Za-z0-9_+=,.@-]{1,64}$", arn))])
    error_message = "Each of deployers must be the ARN of an IAM role, such as arn:aws:iam::111122223333:role/acme-orders-dev-runner: no user, no session and no wildcard."
  }

  # The factory's, the company's, AWS's and people's roles, and the administrator roles that the
  # boundary item protects (its identity.tf).
  validation {
    condition     = !anytrue([for arn in var.deployers : can(regex("^[^/]*/(([Ff][Aa][Cc][Tt][Oo][Rr][Yy]|company/|aws-reserved/|aws-service-role/|.*AWSReservedSSO_).*|(.*/)?(stacksets-exec-.*|AWSCloudFormationStackSetExecutionRole|AWSControlTowerExecution|AWSAFTExecution|AWSAFTService|OrganizationAccountAccessRole))$", arn))])
    error_message = "deployers must not name the factory's roles, administrator roles that AWS or the company adds to accounts (such as OrganizationAccountAccessRole), the company's under /company/, AWS's own, or those that people sign in with through Identity Center (AWSReservedSSO_...)."
  }

  validation {
    condition     = length(distinct(var.deployers)) == length(var.deployers)
    error_message = "deployers must not name a role twice."
  }
}
