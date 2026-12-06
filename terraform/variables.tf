# TODO: Preencha terraform.tfvars com seus valores antes de executar terraform apply

variable "aws_region" {
  description = "Região AWS (o Learner Lab usa us-east-1)"
  type        = string
  default     = "us-east-1"
}

variable "vpc_cidr" {
  description = "Bloco CIDR da VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "ssh_allowed_cidr" {
  description = "CIDR autorizado a acessar a porta 22 (use seu IP, ex.: 203.0.113.10/32)"
  type        = string
}

variable "public_key" {
  description = "Chave pública SSH para o key pair da EC2"
  type        = string
}

variable "db_name" {
  description = "Nome do banco de dados PostgreSQL"
  type        = string
  default     = "moodle"
}

variable "db_user" {
  description = "Usuário do banco de dados PostgreSQL"
  type        = string
  default     = "moodle"
}

variable "db_password" {
  description = "Senha do banco de dados PostgreSQL"
  type        = string
  sensitive   = true
}

variable "alert_email" {
  description = "E-mail que recebe os alertas do CloudWatch (vazio = sem e-mail)"
  type        = string
  default     = ""
}

variable "enable_bedrock" {
  description = "Liga a análise por IA (Bedrock) na Lambda de AIOps"
  type        = bool
  default     = true
}

variable "bedrock_model_id" {
  description = "Modelo do Bedrock usado pela Lambda de AIOps"
  type        = string
  default     = "amazon.nova-micro-v1:0"
}
