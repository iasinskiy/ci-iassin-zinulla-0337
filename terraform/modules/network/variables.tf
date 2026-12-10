variable "resource_prefix" {
  type = string
}

variable "vpc_cidr" {
  type = string
}

variable "subnet_cidrs_by_az" {
  type = map(object({
    public = string
    app    = string
    db     = string
  }))
}

variable "nat_availability_zone" {
  type = string
}

variable "postgresql_port" {
  type = number
}

variable "clickhouse_port" {
  type = number
}
