variable "pattern" {
  description = "The naming pattern, holding {resource}: context.naming.pattern."
  type        = string

  validation {
    condition     = strcontains(var.pattern, "{resource}")
    error_message = "The pattern must contain {resource}, or every resource would get the same name."
  }
}

variable "name" {
  description = "What replaces {resource}."
  type        = string
}

variable "max_length" {
  description = "The longest value allowed."
  type        = number

  validation {
    condition     = var.max_length >= 8 && floor(var.max_length) == var.max_length
    error_message = "max_length must be a whole number, at least 8: a cut name keeps one character and a hyphen before its 6-character hash."
  }
}

variable "compact" {
  description = "Keep letters and digits only, for names that allow nothing else."
  type        = bool
  default     = false
}
