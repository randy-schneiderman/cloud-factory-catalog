output "place_ids" {
  description = "The management group of every path in hierarchy, as /providers/Microsoft.Management/managementGroups/<name>."
  value       = tomap({ for path in var.hierarchy : path => local.groups[path].id })
}
