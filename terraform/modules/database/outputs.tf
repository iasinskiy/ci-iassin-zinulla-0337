output "instances" {
  description = "Private endpoints and EC2 IDs for SSM sessions."
  value = {
    for name, instance in aws_instance.database : name => {
      instance_id = instance.id
      private_ip  = instance.private_ip
      port        = name == "clickhouse" ? var.clickhouse_port : var.postgresql_port
    }
  }
}

output "private_ips" {
  description = "Configured static addresses for database clients."
  value       = local.addresses
}

output "postgres_data_volume_ids" {
  value = { for name, volume in aws_ebs_volume.postgres : name => volume.id }
}

output "postgres_snapshot_policy_id" {
  value = aws_dlm_lifecycle_policy.postgres.id
}
