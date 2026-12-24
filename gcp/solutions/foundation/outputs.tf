output "place_ids" {
  description = "The folder of every path in hierarchy, as folders/<number>."
  value       = tomap({ for path in var.hierarchy : path => local.folders[path].name })
}
