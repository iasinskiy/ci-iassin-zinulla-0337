output "vpc_id" {
  value = module.network.vpc_id
}

output "subnet_ids" {
  description = "Subnet IDs grouped by tier and then availability zone."
  value       = module.network.subnet_ids
}

output "route_table_ids" {
  value = module.network.route_table_ids
}

output "nat_gateway_id" {
  value = module.network.nat_gateway_id
}

output "db_network_acl_id" {
  value = module.network.db_network_acl_id
}

output "storage_bucket_name" {
  value = module.storage_secrets.bucket_name
}

output "platform_secret_arn" {
  value = module.storage_secrets.platform_secret_arn
}

output "database_secret_arn" {
  value = module.storage_secrets.database_secret_arn
}

output "security_group_ids" {
  value = module.security_iam.security_group_ids
}

output "instance_profile_names" {
  value = module.security_iam.instance_profile_names
}

output "app_target_port" {
  value = var.app_target_port
}

output "database_instances" {
  value = module.database.instances
}

output "postgres_data_volume_ids" {
  value = module.database.postgres_data_volume_ids
}

output "postgres_snapshot_policy_id" {
  value = module.database.postgres_snapshot_policy_id
}

output "ecr_repository_url" {
  value = aws_ecr_repository.app.repository_url
}

output "github_actions_role_arn" {
  description = "IAM role assumed by GitHub Actions through OIDC."
  value       = aws_iam_role.github_actions.arn
}

output "alb_url" {
  value = one(module.compute[*].alb_url)
}

output "k3s_server_instance_id" {
  value = one(module.compute[*].server_instance_id)
}

output "alb_target_group_arn" {
  value = one(module.compute[*].target_group_arn)
}

output "observability" {
  value = module.observability.resources
}
