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

  validation {
    condition = alltrue([for role in var.project_roles :
    !contains(["roles/owner", "roles/editor", "roles/resourcemanager.projectIamAdmin"], role) && !startswith(role, "roles/iam.")])
    error_message = "A workload may not get roles/owner, roles/editor, roles/resourcemanager.projectIamAdmin or a roles/iam.* role: each could let it take more rights than it was given."
  }
}
