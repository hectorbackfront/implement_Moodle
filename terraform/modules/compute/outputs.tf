# TODO: Add more outputs if you need to expose additional EC2 attributes

output "public_ip" {
  description = "Public IP address of the EC2 instance"
  value       = aws_instance.this.public_ip
}

output "public_dns" {
  description = "Public DNS name of the EC2 instance"
  value       = aws_instance.this.public_dns
}

output "instance_id" {
  description = "ID of the EC2 instance (used by CloudWatch alarms)"
  value       = aws_instance.this.id
}
