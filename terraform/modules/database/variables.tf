# TODO: Set a strong db_password in terraform.tfvars or via environment variable TF_VAR_db_password

variable "private_subnet_ids" {
  description = "List of private subnet IDs for the RDS subnet group"
  type        = list(string)
}

variable "sg_db_id" {
  description = "ID of the security group for the RDS instance"
  type        = string
}

variable "db_name" {
  description = "Name of the PostgreSQL database"
  type        = string
  default     = "moodle"
}

variable "db_user" {
  description = "Master username for the PostgreSQL database"
  type        = string
  default     = "moodle"
}

variable "db_password" {
  description = "Master password for the PostgreSQL database"
  type        = string
  sensitive   = true
}

variable "name_prefix" {
  description = "Prefix for resource names"
  type        = string
  default     = "moodle"
}
