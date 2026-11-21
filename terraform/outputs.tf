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
