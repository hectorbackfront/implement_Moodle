# TODO: Adicione outputs extras se precisar expor mais atributos da rede
output "vpc_id" {
  description = "ID da VPC"
  value       = aws_vpc.this.id
}

output "public_subnet_ids" {
  description = "IDs das subnets públicas"
  value       = aws_subnet.public[*].id
}

output "private_subnet_ids" {
  description = "IDs das subnets privadas"
  value       = aws_subnet.private[*].id
}

output "sg_app_id" {
  description = "ID do Security Group da aplicação (EC2)"
  value       = aws_security_group.app.id
}

output "sg_db_id" {
  description = "ID do Security Group do banco (RDS)"
  value       = aws_security_group.db.id
}
