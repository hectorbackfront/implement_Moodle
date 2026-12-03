# TODO: Revise os CIDRs das subnets se necessário
variable "vpc_cidr" {
  description = "Bloco CIDR da VPC"
  type        = string
}

variable "ssh_allowed_cidr" {
  description = "CIDR autorizado a acessar a porta 22 da EC2"
  type        = string

  validation {
    condition     = var.ssh_allowed_cidr != "0.0.0.0/0"
    error_message = "ssh_allowed_cidr não pode ser 0.0.0.0/0; restrinja ao seu IP."
  }
}

variable "public_subnet_cidrs" {
  description = "CIDRs das subnets públicas (uma por AZ)"
  type        = list(string)
  default     = ["10.0.1.0/24", "10.0.2.0/24"]
}

variable "private_subnet_cidrs" {
  description = "CIDRs das subnets privadas (uma por AZ)"
  type        = list(string)
  default     = ["10.0.11.0/24", "10.0.12.0/24"]
}

variable "name_prefix" {
  description = "Prefixo usado nos nomes dos recursos"
  type        = string
  default     = "moodle"
}
