variable "aws_region" {
  type = string
}

variable "resource_prefix" {
  type = string
}

variable "db_subnet_ids" {
  type = map(string)
}

variable "subnet_cidrs_by_az" {
  type = map(object({ app = string, db = string }))
}

variable "security_group_ids" {
  type = map(string)
}

variable "db_instance_profile_name" {
  type = string
}

variable "postgresql_port" {
  type = number
}

variable "clickhouse_port" {
  type = number
}

variable "bucket_name" {
  type = string
}

variable "database_secret_arn" {
  type = string
}

variable "platform_secret_arn" {
  type = string
}

variable "backup_retention_days" {
  type = number
}
