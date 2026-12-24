output "value" {
  description = "The name, at most max_length characters."
  value       = length(local.plain) <= var.max_length ? local.plain : local.long
}
