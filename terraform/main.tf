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

module "database" {
  source = "./modules/database"

  aws_region               = var.aws_region
  resource_prefix          = var.resource_prefix
  db_subnet_ids            = module.network.subnet_ids.db
  subnet_cidrs_by_az       = var.subnet_cidrs_by_az
  security_group_ids       = module.security_iam.security_group_ids
  db_instance_profile_name = module.security_iam.instance_profile_names.db
  postgresql_port          = local.postgresql_port
  clickhouse_port          = local.clickhouse_port
  bucket_name              = module.storage_secrets.bucket_name
  database_secret_arn      = module.storage_secrets.database_secret_arn
  platform_secret_arn      = module.storage_secrets.platform_secret_arn
  backup_retention_days    = var.backup_retention_days

  # Complete routes, access rules, bucket settings and secret versions before bootstrap.
  depends_on = [module.network, module.security_iam, module.storage_secrets]
}
resource "aws_ecr_repository" "app" {
  name                 = "${var.resource_prefix}-app"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Expire untagged images after 14 days"
      selection = {
        tagStatus   = "untagged"
        countType   = "sinceImagePushed"
        countUnit   = "days"
        countNumber = var.backup_retention_days
      }
      action = { type = "expire" }
    }]
  })
}

module "compute" {
  source = "./modules/compute"
  count  = var.app_image_tag == null ? 0 : 1

  aws_region              = var.aws_region
  resource_prefix         = var.resource_prefix
  vpc_id                  = module.network.vpc_id
  subnet_ids              = module.network.subnet_ids
  public_subnet_cidrs     = [for subnet in var.subnet_cidrs_by_az : subnet.public]
  server_subnet_cidr      = var.subnet_cidrs_by_az["${var.aws_region}a"].app
  security_group_ids      = module.security_iam.security_group_ids
  instance_profile_name   = module.security_iam.instance_profile_names.app
  platform_secret_arn     = module.storage_secrets.platform_secret_arn
  bucket_name             = module.storage_secrets.bucket_name
  postgres_ip             = module.database.private_ips[var.postgres_writer]
  clickhouse_ip           = module.database.private_ips.clickhouse
  repository_url          = aws_ecr_repository.app.repository_url
  image_tag               = var.app_image_tag
  app_owner               = var.app_owner
  app_target_port         = var.app_target_port
  password_min_length     = var.password_min_length
  password_require_symbol = var.password_require_symbol
  app_log_group_name      = module.observability.app_log_group_name

  depends_on = [module.network, module.security_iam, module.storage_secrets]
}

module "observability" {
  source = "./modules/observability"

  aws_region              = var.aws_region
  resource_prefix         = var.resource_prefix
  enabled                 = var.app_image_tag != null
  alb_arn_suffix          = one(module.compute[*].alb_arn_suffix)
  target_group_arn_suffix = one(module.compute[*].target_group_arn_suffix)
  agents_asg_name         = one(module.compute[*].agents_asg_name)
  server_instance_id      = one(module.compute[*].server_instance_id)
  database_instance_ids   = { for name, instance in module.database.instances : name => instance.instance_id }
}
