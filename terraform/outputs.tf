# Teste do comentário do terraform plan na PR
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

output "alerts_sns_topic_arn" {
  description = "Tópico SNS que recebe os alarmes do Moodle"
  value       = module.monitoring.sns_topic_arn
}

output "aiops_lambda_name" {
  description = "Lambda que analisa os alarmes (logs em /aws/lambda/<nome>)"
  value       = module.monitoring.aiops_lambda_name
}

output "alarm_names" {
  description = "Alarmes do CloudWatch criados para o Moodle"
  value       = module.monitoring.alarm_names
}

output "notifier_ecr_url" {
  description = "Repositório ECR do microserviço moodle-notifier"
  value       = module.registry_notifier.repository_url
}
