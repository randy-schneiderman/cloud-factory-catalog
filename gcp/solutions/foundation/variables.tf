variable "company" {
  description = "Short name of the company. Not used on gcp."
  type        = string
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
    condition     = var.starting_point != "existing" || try(length(var.org.parent_id) > 0, false)
    error_message = "With starting_point existing, org.parent_id must be set: nothing is created outside it."
  }

  validation {
    condition     = var.starting_point != "existing" || var.org.parent_id == null || can(regex("^folders/[0-9]+$", var.org.parent_id))
    error_message = "With starting_point existing, org.parent_id must be a folder, as folders/<number>."
  }
}

variable "hierarchy" {
  description = "Every folder to create, as paths. a/b sits under a, listed or not."
  type        = list(string)

  validation {
    condition     = alltrue([for path in var.hierarchy : length(split("/", path)) <= 5])
    error_message = "A place is at most five levels deep, such as a/b/c/d/e. Too deep: ${join(", ", [for path in var.hierarchy : path if length(split("/", path)) > 5])}."
  }

  # Google's rule for a folder's display name.
  validation {
    condition = alltrue(flatten([for path in var.hierarchy : [for part in split("/", path) :
    can(regex("^[\\p{L}\\p{N}]([\\p{L}\\p{N}_ -]{0,28}[\\p{L}\\p{N}])?$", part))]]))
    error_message = "Each part of a place names a folder: at most 30 letters, digits, spaces, hyphens and underscores, starting and ending with a letter or digit. Not so: ${join(", ", [for path in var.hierarchy : path if !alltrue([for part in split("/", path) : can(regex("^[\\p{L}\\p{N}]([\\p{L}\\p{N}_ -]{0,28}[\\p{L}\\p{N}])?$", part))])])}."
  }
}

variable "policies" {
  description = "The company's own organization policies. document is the text of the policy's file."
  type = list(object({
    name     = string
    place    = string
    document = string
  }))
}

variable "tags" {
  description = "Company tags. Folders and organization policies take no labels, so they are not used."
  type        = map(string)
}
