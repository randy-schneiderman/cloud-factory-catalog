variable "company" {
  description = "Short name of the company."
  type        = string
}

variable "starting_point" {
  description = "new: the organization is empty. existing: build only below org.parent_id."
  type        = string

  validation {
    condition     = contains(["new", "existing"], var.starting_point)
    error_message = "starting_point must be new or existing."
  }
}

variable "org" {
  description = "Where to build: the organization root, the management account and, if set, the OU to build under."
  type = object({
    root_id    = string
    billing_id = string
    parent_id  = optional(string)
  })

  validation {
    condition     = var.starting_point != "existing" ? true : can(regex("^ou-[0-9a-z]{4,32}-[0-9a-z]{8,32}$", var.org.parent_id))
    error_message = "With an existing organization, org.parent_id must be the ID of an OU, such as ou-ab12-11111111: nothing is created at the root."
  }
}

variable "hierarchy" {
  description = "Every place to create, as paths such as workloads/prod."
  type        = list(string)

  # aws nests five levels of OUs, and an OU given as org.parent_id is already one of them.
  validation {
    condition = alltrue([
      for path in var.hierarchy : length(split("/", path)) <= (
        startswith(coalesce(var.org.parent_id, var.org.root_id), "ou-") ? 4 : 5
      )
    ])
    error_message = "hierarchy is too deep: aws nests at most 5 levels of OUs below the root, so at most 4 below an OU given as org.parent_id, which an existing organization always has. Too deep: ${join(", ", [for path in var.hierarchy : path if length(split("/", path)) > (startswith(coalesce(var.org.parent_id, var.org.root_id), "ou-") ? 4 : 5)])}."
  }
}

variable "policies" {
  description = "The company's own service control policies. `document` is the text of the policy's file, used as written."
  type = list(object({
    name     = string
    place    = string
    document = string
  }))

  validation {
    condition     = length(var.policies) == length(distinct([for policy in var.policies : policy.name]))
    error_message = "Each policy needs its own name. Given: ${join(", ", [for policy in var.policies : policy.name])}."
  }

  validation {
    condition     = alltrue([for policy in var.policies : contains(var.hierarchy, policy.place)])
    error_message = "A policy's place must be in hierarchy. ${join("; ", [for policy in var.policies : "policy ${policy.name}: ${policy.place} is not in hierarchy" if !contains(var.hierarchy, policy.place)])}."
  }

  validation {
    condition     = alltrue([for policy in var.policies : can(keys(jsondecode(policy.document)))])
    error_message = "A policy's document must be a JSON object. It is not in: ${join(", ", [for policy in var.policies : policy.name if !can(keys(jsondecode(policy.document)))])}."
  }

  # AWS's quota. The text is sent as written, so spaces and line breaks count.
  # length() counts a CRLF line break, and a letter with its combining marks, as one character, so
  # AWS may still refuse a document that is very near the limit.
  validation {
    condition     = alltrue([for policy in var.policies : length(policy.document) <= 10240])
    error_message = "A service control policy takes at most 10240 characters, spaces and line breaks included. Too long: ${join(", ", [for policy in var.policies : policy.name if length(policy.document) > 10240])}."
  }

  # AWS attaches at most 10 to an OU, and FullAWSAccess, which it attaches itself, is one.
  validation {
    condition = alltrue([
      for policy in var.policies : length([for other in var.policies : other if other.place == policy.place]) <= 9
    ])
    error_message = "A place takes at most 9 policies of the company: AWS allows 10, and its own FullAWSAccess is one. Over that: ${join("; ", distinct([for policy in var.policies : "${policy.place} has ${join(", ", [for other in var.policies : other.name if other.place == policy.place])}" if length([for other in var.policies : other if other.place == policy.place]) > 9]))}."
  }
}

# The provider's default_tags put these on every resource.
variable "tags" {
  description = "Company tags."
  type        = map(string)
}
