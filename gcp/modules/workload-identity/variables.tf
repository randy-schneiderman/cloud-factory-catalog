variable "context" {
  description = "Where the item runs, as the factory passes it."
  type        = any
}

variable "name" {
  description = "The resource part of the service account ID."
  type        = string
}

variable "project_roles" {
  description = "Roles the service account gets on the whole project."
  type        = list(string)
  default     = []
}
