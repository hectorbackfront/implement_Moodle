# TODO: Provide public_key and db_password via terraform.tfvars or environment variables

variable "subnet_id" {
  description = "ID of the public subnet where the EC2 instance will be launched"
  type        = string
}

variable "sg_app_id" {
  description = "ID of the security group for the application EC2 instance"
  type        = string
}

variable "public_key" {
  description = "SSH public key to attach to the EC2 instance"
  type        = string
}

variable "db_host" {
  description = "RDS endpoint hostname"
  type        = string
}

variable "db_port" {
  description = "RDS port number"
  type        = number
  default     = 5432
}

variable "db_name" {
  description = "Database name"
  type        = string
}

variable "db_user" {
  description = "Database username"
  type        = string
}

variable "db_password" {
  description = "Database password"
  type        = string
  sensitive   = true
}

variable "name_prefix" {
  description = "Prefix for resource names"
  type        = string
  default     = "moodle"
}
