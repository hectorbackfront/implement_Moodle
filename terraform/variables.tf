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
