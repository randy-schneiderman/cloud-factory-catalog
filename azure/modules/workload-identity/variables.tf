variable "context" {
  description = "Where the module runs: `boundary`, `naming`, `tags`, `network` and `guardrails`."
  type        = any
}

variable "resource_group" {
  description = "Name of the resource group to create it in."
  type        = string
}

variable "name" {
  description = "Name of the identity, used as it is. It must not start with `factory`."
  type        = string
}

variable "grants" {
  description = "Roles the identity gets. Each key is a label of your choice that is known when planning."
  type = map(object({
    scope = string # resource ID the role applies to
    role  = string # name of the role, built-in or custom, not its ID
  }))
}
