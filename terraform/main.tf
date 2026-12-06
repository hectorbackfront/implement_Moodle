# TODO: Ajuste as variáveis de acordo com seu ambiente antes de aplicar

module "networking" {
  source = "./modules/networking"

  vpc_cidr         = var.vpc_cidr
  ssh_allowed_cidr = var.ssh_allowed_cidr
}

module "database" {
  source = "./modules/database"

  private_subnet_ids = module.networking.private_subnet_ids
  sg_db_id           = module.networking.sg_db_id
  db_name            = var.db_name
  db_user            = var.db_user
  db_password        = var.db_password
}

module "compute" {
  source = "./modules/compute"

  subnet_id   = module.networking.public_subnet_ids[0]
  sg_app_id   = module.networking.sg_app_id
  public_key  = var.public_key
  db_host     = module.database.db_host
  db_port     = module.database.db_port
  db_name     = module.database.db_name
  db_user     = module.database.db_user
  db_password = var.db_password
}

# Aula 12 — alarmes do CloudWatch, detecção de anomalia e Lambda de AIOps
module "monitoring" {
  source = "./modules/monitoring"

  instance_id      = module.compute.instance_id
  db_identifier    = module.database.db_identifier
  alert_email      = var.alert_email
  enable_bedrock   = var.enable_bedrock
  bedrock_model_id = var.bedrock_model_id
}

# Aula 13 — repositório ECR do microserviço moodle-notifier
module "registry_notifier" {
  source = "./modules/registry"

  repository_name = "moodle-notifier"
}
