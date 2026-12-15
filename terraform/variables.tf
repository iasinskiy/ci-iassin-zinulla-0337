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

variable "app_image_tag" {
  description = "Full Git SHA of the ARM64 image already published to ECR. Null provisions ECR without compute."
  type        = string
  default     = null

  validation {
    condition     = var.app_image_tag == null ? true : can(regex("^[0-9a-f]{40}$", var.app_image_tag))
    error_message = "app_image_tag must be a full lowercase Git SHA."
  }
}

variable "app_owner" {
  description = "Student name and ID displayed by the deployed application."
  type        = string
  default     = "Iassin Zinulla (0337)"
}

variable "postgres_writer" {
  description = "PostgreSQL node currently accepting writes. Use pg_replica after promotion."
  type        = string
  default     = "pg_primary"

  validation {
    condition     = contains(["pg_primary", "pg_replica"], var.postgres_writer)
    error_message = "postgres_writer must be pg_primary or pg_replica."
  }
}
