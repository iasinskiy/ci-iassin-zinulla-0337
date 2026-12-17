variable "aws_region" {
  type = string
}

variable "resource_prefix" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  type = object({ public = map(string), app = map(string) })
}

variable "public_subnet_cidrs" {
  type = list(string)
}

variable "server_subnet_cidr" {
  type = string
}

variable "security_group_ids" {
  type = map(string)
}

variable "instance_profile_name" {
  type = string
}

variable "platform_secret_arn" {
  type = string
}

variable "bucket_name" {
  type = string
}

variable "postgres_ip" {
  type = string
}

variable "clickhouse_ip" {
  type = string
}

variable "repository_url" {
  type = string
}

variable "image_tag" {
  type = string
}

variable "app_owner" {
  type = string
}

variable "app_target_port" {
  type = number
}

variable "password_min_length" {
  type = number
}

variable "password_require_symbol" {
  type = bool
}
variable "app_log_group_name" {
  type = string
}
