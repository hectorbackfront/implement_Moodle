# TODO: Após terraform apply, use estes outputs para acessar os recursos criados

output "vpc_id" {
  description = "ID da VPC"
  value       = module.networking.vpc_id
}

output "public_subnet_ids" {
  description = "IDs das subnets públicas"
  value       = module.networking.public_subnet_ids
}

output "private_subnet_ids" {
  description = "IDs das subnets privadas"
  value       = module.networking.private_subnet_ids
}

output "sg_app_id" {
  description = "ID do Security Group da aplicação (EC2)"
  value       = module.networking.sg_app_id
}

output "sg_db_id" {
  description = "ID do Security Group do banco (RDS)"
  value       = module.networking.sg_db_id
}

output "moodle_public_ip" {
  description = "IP público da instância EC2"
  value       = module.compute.public_ip
}

output "moodle_public_dns" {
  description = "DNS público da instância EC2 — acesse o Moodle em http://<valor>"
  value       = module.compute.public_dns
}

output "db_host" {
  description = "Endpoint do RDS PostgreSQL"
  value       = module.database.db_host
}

output "db_port" {
  description = "Porta do RDS PostgreSQL"
  value       = module.database.db_port
}
