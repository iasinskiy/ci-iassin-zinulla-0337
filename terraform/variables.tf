variable "aws_region" {
  description = "AWS region for the project."
  type        = string
}

variable "resource_prefix" {
  description = "Prefix for resource names and value of the Project tag."
  type        = string
}

variable "vpc_cidr" {
  description = "IPv4 CIDR of the VPC."
  type        = string
}

variable "subnet_cidrs_by_az" {
  description = "Public, app and database IPv4 CIDRs keyed by availability zone."
  type = map(object({
    public = string
    app    = string
    db     = string
  }))
}

variable "nat_availability_zone" {
  description = "Availability zone hosting the shared NAT gateway."
  type        = string
}

variable "backup_retention_days" {
  description = "S3 lifecycle expiration in days."
  type        = number
}

variable "password_min_length" {
  description = "Length of generated database passwords."
  type        = number
}

variable "password_require_symbol" {
  description = "Whether generated database passwords must contain a symbol."
  type        = bool
}

variable "app_target_port" {
  description = "TCP port on k3s nodes used by the ALB target group."
  type        = number
  default     = 30080
}
