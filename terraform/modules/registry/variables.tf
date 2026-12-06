# TODO: Ajuste keep_last_images conforme quantas versões você quer poder voltar

variable "repository_name" {
  description = "Nome do repositório ECR"
  type        = string
}

variable "keep_last_images" {
  description = "Quantas imagens manter no repositório"
  type        = number
  default     = 10
}
