output "host" {
  description = "Host name of the database, on port 5432."
  value       = aws_db_instance.this.address
  # So that whatever connects does not start before it is let in.
  depends_on = [aws_vpc_security_group_ingress_rule.client]
}

output "database" {
  description = "Name of the database."
  value       = aws_db_instance.this.db_name
}

output "user" {
  description = "User to sign in as."
  value       = aws_db_instance.this.username
}

output "secret_arn" {
  description = "ARN of the secret that holds the password. Never the password."
  value       = aws_db_instance.this.master_user_secret[0].secret_arn
}
