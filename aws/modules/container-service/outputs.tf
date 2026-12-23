output "url" {
  description = "Address of the service, reachable from the network's subnets only. HTTPS only with a certificate."
  value       = "${lower(local.scheme)}://${aws_lb.this.dns_name}"
  # So that nobody is sent there before it answers.
  depends_on = [aws_ecs_service.this, aws_vpc_security_group_ingress_rule.load_balancer]
}

output "role_arn" {
  description = "ARN of the role the app runs as."
  value       = module.task_role.role_arn
}

output "security_group_id" {
  description = "Security group of the containers, to let them in elsewhere."
  value       = aws_security_group.this.id
}
