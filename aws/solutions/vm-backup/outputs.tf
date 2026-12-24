output "instance_id" {
  description = "ID of the VM."
  value       = aws_instance.this.id
}

output "private_ip" {
  description = "Its address in the company's network."
  value       = aws_instance.this.private_ip
}

output "instance_identity" {
  description = "ARN of the role the VM runs as."
  value       = module.instance_role.role_arn
}
