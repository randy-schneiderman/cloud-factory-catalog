variable "context" {
  description = "Where the module runs: `boundary`, `naming`, `tags`, `network` and `guardrails`."
  type        = any
}

variable "resource_group" {
  description = "Name of the resource group to create it in."
  type        = string
}

variable "name" {
  description = "Name of the private endpoint, used as it is."
  type        = string
}

variable "target_id" {
  description = "Resource ID of the service the endpoint reaches."
  type        = string
}

variable "subresource" {
  description = "Which part of the service, such as `blob`, `vault` or `postgresqlServer`."
  type        = string
}

variable "zone" {
  description = "Name of the private DNS zone for this part, such as `privatelink.blob.core.windows.net`."
  type        = string
}

variable "subnet_id" {
  description = "Resource ID of the company's subnet the address comes from."
  type        = string
}

variable "private_dns_zones" {
  description = "Zone name to resource ID of the company's private DNS zones. Leave empty if the company's automation registers endpoints."
  type        = map(string)
  default     = {}
}
