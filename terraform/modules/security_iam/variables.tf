variable "resource_prefix" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "app_target_port" {
  type = number
}

variable "postgresql_port" {
  type = number
}

variable "clickhouse_port" {
  type = number
}

variable "bucket_arn" {
  type = string
}

variable "platform_secret_arn" {
  type = string
}

variable "database_secret_arn" {
  type = string
}
