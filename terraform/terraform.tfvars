aws_region              = "eu-central-1"
resource_prefix         = "ci-iassin-zinulla-0337"
vpc_cidr                = "10.29.0.0/16"
nat_availability_zone   = "eu-central-1a"
backup_retention_days   = 14
password_min_length     = 12
password_require_symbol = false

subnet_cidrs_by_az = {
  "eu-central-1a" = {
    public = "10.29.1.0/24"
    app    = "10.29.11.0/24"
    db     = "10.29.21.0/24"
  }
  "eu-central-1b" = {
    public = "10.29.2.0/24"
    app    = "10.29.12.0/24"
    db     = "10.29.22.0/24"
  }
}
