output "value" {
  description = "The name, at most `max_length` characters."
  value       = length(local.base) <= var.max_length ? local.base : "${local.cut}${local.suffix}"
}
