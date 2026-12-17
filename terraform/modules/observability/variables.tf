variable "aws_region" {
  type = string
}

variable "resource_prefix" {
  type = string
}

variable "enabled" {
  type = bool
}

variable "alb_arn_suffix" {
  type = string
}

variable "target_group_arn_suffix" {
  type = string
}

variable "agents_asg_name" {
  type = string
}

variable "server_instance_id" {
  type = string
}

variable "database_instance_ids" {
  type = map(string)
}
