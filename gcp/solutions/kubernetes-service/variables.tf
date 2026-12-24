variable "context" {
  description = "Where the item runs, as the factory passes it."
  type        = any

  validation {
    condition = length([for subnet in try(var.context.network.subnets, []) : subnet
    if split("/", subnet)[3] == var.context.boundary.region]) > 0
    error_message = "context.network must have a subnet in the boundary's region, for the cluster."
  }
}

variable "name" {
  description = "Name of this use, which keeps its resources apart from those of another use. Never change it later: the run fails, or what runs under the old name is removed."
  type        = string
  default     = "cluster"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,18}[a-z0-9]$", var.name))
    error_message = "name must be 2 to 20 lower-case letters, digits and hyphens, starting with a letter and not ending with a hyphen."
  }
}

variable "namespace" {
  description = "Kubernetes namespace of the workload that gets the cloud identity. Not one of Kubernetes itself (kube-)."
  type        = string
  default     = "default"

  validation {
    condition     = !startswith(var.namespace, "kube-") && can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", var.namespace))
    error_message = "namespace must be 1 to 63 lower-case letters, digits and hyphens, starting and ending with a letter or digit, and not start with kube-."
  }
}

variable "service_account" {
  description = "Kubernetes service account of the workload that gets the cloud identity."
  type        = string
  default     = "app"

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", var.service_account))
    error_message = "service_account must be 1 to 63 lower-case letters, digits and hyphens, starting and ending with a letter or digit."
  }
}

variable "subnet" {
  description = "Name of the subnet to use. Null: the network's first one in the boundary's region."
  type        = string
  default     = null

  validation {
    condition = var.subnet == null || contains([for subnet in try(var.context.network.subnets, []) : split("/", subnet)[5]
    if split("/", subnet)[3] == var.context.boundary.region], coalesce(var.subnet, "-"))
    error_message = "subnet must be one of the network's subnets in the boundary's region: ${join(", ", [for subnet in try(var.context.network.subnets, []) : split("/", subnet)[5] if split("/", subnet)[3] == var.context.boundary.region])}."
  }
}

variable "pods_range" {
  description = "Name of the subnet's secondary range for pods."
  type        = string

  validation {
    condition     = can(regex("^[a-z]([a-z0-9-]{0,61}[a-z0-9])?$", var.pods_range))
    error_message = "pods_range must be 1 to 63 lower-case letters, digits and hyphens, starting with a letter and not ending with a hyphen."
  }
}

variable "services_range" {
  description = "Name of the subnet's secondary range for Kubernetes services."
  type        = string

  validation {
    condition     = can(regex("^[a-z]([a-z0-9-]{0,61}[a-z0-9])?$", var.services_range))
    error_message = "services_range must be 1 to 63 lower-case letters, digits and hyphens, starting with a letter and not ending with a hyphen."
  }
}

# Never a public range: the control plane is for the company network only.
variable "api_clients" {
  description = "Private address ranges that may reach the cluster's control plane beside the cluster itself."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for range in var.api_clients : can(regex("^(10([.]([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])){3}/([89]|[12][0-9]|3[0-2])|172[.](1[6-9]|2[0-9]|3[01])([.]([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])){2}/(1[2-9]|2[0-9]|3[0-2])|192[.]168([.]([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])){2}/(1[6-9]|2[0-9]|3[0-2]))$", range))])
    error_message = "Each of api_clients must be one of the private address ranges, within 10.0.0.0/8, 172.16.0.0/12 or 192.168.0.0/16, such as 10.8.0.0/24. Refused: ${join(", ", [for range in var.api_clients : range if !can(regex("^(10([.]([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])){3}/([89]|[12][0-9]|3[0-2])|172[.](1[6-9]|2[0-9]|3[01])([.]([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])){2}/(1[2-9]|2[0-9]|3[0-2])|192[.]168([.]([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])){2}/(1[6-9]|2[0-9]|3[0-2]))$", range))])}."
  }
}

# Machines only: no person gets write access.
variable "deployers" {
  description = "Who may deploy into the cluster, as IAM members. Nobody by default."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for deployer in var.deployers : can(regex("^(serviceAccount:[a-z0-9-]+@[a-z0-9.-]+[.]gserviceaccount[.]com|principal://iam[.]googleapis[.]com/projects/[0-9]+/locations/global/workloadIdentityPools/[a-z0-9.-]+/subject/[A-Za-z0-9._:/@+=-]+)$", deployer))])
    error_message = "Each of deployers starts with serviceAccount: and holds a service account's email, or is one principal:// of a workload identity pool. It names no person, group or set. Refused: ${join(", ", [for deployer in var.deployers : deployer if !can(regex("^(serviceAccount:[a-z0-9-]+@[a-z0-9.-]+[.]gserviceaccount[.]com|principal://iam[.]googleapis[.]com/projects/[0-9]+/locations/global/workloadIdentityPools/[a-z0-9.-]+/subject/[A-Za-z0-9._:/@+=-]+)$", deployer))])}."
  }
}
