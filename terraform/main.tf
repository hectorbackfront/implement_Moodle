module "networking" {
  source = "./modules/networking"

  vpc_cidr         = var.vpc_cidr
  ssh_allowed_cidr = var.ssh_allowed_cidr
}
