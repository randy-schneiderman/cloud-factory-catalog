output "url" {
  description = "Address of the service, reachable from the company network only."
  # Whether AWS gives the address with https:// is not known.
  value = "https://${trimsuffix(trimprefix(aws_ecs_express_gateway_service.this.ingress_paths[0].endpoint, "https://"), "/")}"
}

output "role_arn" {
  description = "ARN of the role the app runs as."
  value       = module.task_role.role_arn
}

output "security_group_id" {
  description = "Security group of the containers, to let them in elsewhere."
  value       = aws_security_group.this.id
}
