variable "pattern" {
  description = "Naming pattern of the boundary, holding {resource}."
  type        = string

  validation {
    condition     = strcontains(var.pattern, "{resource}")
    error_message = "pattern must hold {resource}, or every resource would get the same name."
  }
}

variable "name" {
  description = "What replaces {resource}."
  type        = string
}

variable "max_length" {
  description = "Longest name the resource takes."
  type        = number

  validation {
    condition     = var.max_length >= 8 && var.max_length == floor(var.max_length)
    error_message = "max_length must be a whole number of at least 8, to leave room for the hash."
  }
}

variable "compact" {
  description = "Keep only letters and digits."
  type        = bool
  default     = false
}
