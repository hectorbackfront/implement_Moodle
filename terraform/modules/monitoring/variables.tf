# TODO: Ajuste os limiares dos alarmes conforme o comportamento real do Moodle em produção

variable "name_prefix" {
  description = "Prefixo dos nomes dos recursos"
  type        = string
  default     = "moodle"
}

variable "instance_id" {
  description = "ID da instância EC2 que roda o Moodle"
  type        = string
}

variable "db_identifier" {
  description = "Identificador da instância RDS do Moodle"
  type        = string
}

variable "alert_email" {
  description = "E-mail que recebe os alertas (vazio = sem assinatura por e-mail)"
  type        = string
  default     = ""
}

variable "cpu_threshold" {
  description = "Percentual de CPU da EC2 que dispara o alarme estático"
  type        = number
  default     = 80
}

variable "db_free_storage_threshold_bytes" {
  description = "Espaço livre mínimo no RDS antes de alertar (bytes)"
  type        = number
  default     = 2147483648 # 2 GiB
}

variable "anomaly_band_width" {
  description = "Largura da banda de anomalia (desvios-padrão) usada pelo CloudWatch"
  type        = number
  default     = 2
}

variable "bedrock_model_id" {
  description = "Modelo do Amazon Bedrock usado pela Lambda de AIOps"
  type        = string
  default     = "amazon.nova-micro-v1:0"
}

variable "enable_bedrock" {
  description = "Se false, a Lambda usa só a análise por regras (sem chamar o Bedrock)"
  type        = bool
  default     = true
}
