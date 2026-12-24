variable "company" {
  description = "Short name of the company. Every management group's name starts with it."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9]{2,12}$", var.company))
    error_message = "company must be 2 to 12 letters or digits."
  }
}

variable "starting_point" {
  description = "new builds under org.root_id, existing under org.parent_id."
  type        = string

  validation {
    condition     = contains(["new", "existing"], var.starting_point)
    error_message = "starting_point must be new or existing."
  }
}

variable "org" {
  description = "Where to build. billing_id is not used by this module."
  type = object({
    root_id    = string
    billing_id = string
    parent_id  = optional(string)
  })

  validation {
    condition     = var.starting_point != "existing" || try(can(regex("^/providers/Microsoft.Management/managementGroups/[A-Za-z0-9_().-]+$", var.org.parent_id)), false)
    error_message = "With starting_point existing, org.parent_id must be a management group, as /providers/Microsoft.Management/managementGroups/<name>: nothing is created outside it."
  }
}

variable "hierarchy" {
  description = "Every management group to create, as paths. a/b sits under a, listed or not."
  type        = list(string)

  validation {
    condition     = alltrue([for path in var.hierarchy : can(regex("^[a-z0-9]([a-z0-9_-]*[a-z0-9])?(/[a-z0-9]([a-z0-9_-]*[a-z0-9])?){0,4}$", path))])
    error_message = "A place is a lower-case path of at most five levels, such as workloads/prod. Not so: ${join(", ", [for path in var.hierarchy : path if !can(regex("^[a-z0-9]([a-z0-9_-]*[a-z0-9])?(/[a-z0-9]([a-z0-9_-]*[a-z0-9])?){0,4}$", path))])}."
  }

  # Azure's limit for a management group's name, which is <company>-<path with / as ->.
  validation {
    condition     = alltrue([for path in var.hierarchy : length("${var.company}-${path}") <= 90])
    error_message = "A management group is named ${var.company}-<path>, at most 90 characters. Too long: ${join(", ", [for path in var.hierarchy : path if length("${var.company}-${path}") > 90])}."
  }

  # a/b and a-b would both be <company>-a-b. Every place and every place above one is compared.
  validation {
    condition = length(distinct(flatten([for path in var.hierarchy :
      [for depth in range(length(split("/", path))) : join("/", slice(split("/", path), 0, depth + 1))]]))) == length(distinct(flatten([for path in var.hierarchy :
    [for depth in range(length(split("/", path))) : join("-", slice(split("/", path), 0, depth + 1))]])))
    error_message = "Two places would give management groups of one name, as a/b and a-b do: a name is <company>-<path with / as ->. Rename one of them in: ${join(", ", var.hierarchy)}."
  }
}

variable "policies" {
  description = "The company's own policy definitions. document is the text of the policy's file: the properties object of an Azure Policy definition, as JSON."
  type = list(object({
    name     = string
    place    = string
    document = string
  }))

  # A policy's name is the name of its definition and assignment in Azure, or the start of it.
  validation {
    condition     = alltrue([for policy in var.policies : can(regex("^[A-Za-z0-9_-]([A-Za-z0-9 _.-]*[A-Za-z0-9_-])?$", policy.name))])
    error_message = "A policy's name may hold letters, digits, spaces, hyphens, underscores and dots, and may not start or end with a space or dot. Not so: ${join(", ", [for policy in var.policies : policy.name if !can(regex("^[A-Za-z0-9_-]([A-Za-z0-9 _.-]*[A-Za-z0-9_-])?$", policy.name))])}."
  }

  validation {
    condition     = length(distinct([for policy in var.policies : lower(policy.name)])) == length(var.policies)
    error_message = "Two policies have one name. Azure does not tell names apart by their case."
  }
}

variable "tags" {
  description = "Company tags. Management groups and policies take no tags, so they are not used."
  type        = map(string)
}
