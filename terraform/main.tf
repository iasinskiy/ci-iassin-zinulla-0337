locals {
  postgresql_port = 5432
  clickhouse_port = 8123
}

module "network" {
  source = "./modules/network"

  resource_prefix       = var.resource_prefix
  vpc_cidr              = var.vpc_cidr
  subnet_cidrs_by_az    = var.subnet_cidrs_by_az
  nat_availability_zone = var.nat_availability_zone
  postgresql_port       = local.postgresql_port
  clickhouse_port       = local.clickhouse_port
}

module "storage_secrets" {
  source = "./modules/storage_secrets"

  resource_prefix         = var.resource_prefix
  backup_retention_days   = var.backup_retention_days
  password_min_length     = var.password_min_length
  password_require_symbol = var.password_require_symbol
}

module "security_iam" {
  source = "./modules/security_iam"

  resource_prefix     = var.resource_prefix
  vpc_id              = module.network.vpc_id
  app_target_port     = var.app_target_port
  postgresql_port     = local.postgresql_port
  clickhouse_port     = local.clickhouse_port
  bucket_arn          = module.storage_secrets.bucket_arn
  platform_secret_arn = module.storage_secrets.platform_secret_arn
  database_secret_arn = module.storage_secrets.database_secret_arn
}
