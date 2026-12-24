output "place_ids" {
  description = "Each path of hierarchy to the ID of its OU."
  value       = tomap({ for path in var.hierarchy : path => local.unit_ids[path] })
}
