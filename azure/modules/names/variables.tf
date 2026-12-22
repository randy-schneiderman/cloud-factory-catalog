variable "pattern" {
  description = "The company's naming pattern. `{resource}` is replaced by `name`."
  type        = string

  # Without it, every resource of a boundary would get the same name.
  validation {
    condition     = strcontains(var.pattern, "{resource}")
    error_message = "pattern must contain {resource}."
  }
}

variable "name" {
  description = "What the resource is called."
  type        = string
}

variable "max_length" {
  description = "The longest name the resource type accepts, at least 8."
  type        = number

  # A cut name needs room for one of its own characters, a hyphen and the hash.
  validation {
    condition     = var.max_length >= 8 && floor(var.max_length) == var.max_length
    error_message = "max_length must be a whole number of at least 8."
  }
}

variable "compact" {
  description = "Keep only letters and digits, as storage account names require."
  type        = bool
  default     = false
}
