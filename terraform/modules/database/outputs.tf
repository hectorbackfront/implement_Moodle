# TODO: Add additional outputs if you need to expose more RDS attributes

output "db_host" {
  description = "RDS instance endpoint (hostname)"
  value       = aws_db_instance.this.address
}

output "db_port" {
  description = "RDS instance port"
  value       = aws_db_instance.this.port
}

output "db_name" {
  description = "Database name"
  value       = aws_db_instance.this.db_name
}

output "db_user" {
  description = "Database master username"
  value       = aws_db_instance.this.username
}

output "db_identifier" {
  description = "RDS instance identifier (used by CloudWatch alarms)"
  value       = aws_db_instance.this.identifier
}
