locals {
  subnets = merge([
    for az, cidrs in var.subnet_cidrs_by_az : {
      for tier, cidr in cidrs : "${tier}-${az}" => {
        az   = az
        tier = tier
        cidr = cidr
      }
    }
  ]...)
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "${var.resource_prefix}-vpc" }
}

resource "aws_subnet" "this" {
  for_each = local.subnets

  vpc_id                  = aws_vpc.this.id
  availability_zone       = each.value.az
  cidr_block              = each.value.cidr
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.resource_prefix}-${each.key}"
    Tier = each.value.tier
  }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = { Name = "${var.resource_prefix}-igw" }
}

resource "aws_eip" "nat" {
  domain = "vpc"

  tags = { Name = "${var.resource_prefix}-nat-eip" }
}

resource "aws_nat_gateway" "shared" {
  allocation_id     = aws_eip.nat.id
  subnet_id         = aws_subnet.this["public-${var.nat_availability_zone}"].id
  connectivity_type = "public"

  tags = { Name = "${var.resource_prefix}-nat" }

  depends_on = [aws_internet_gateway.this]
}

resource "aws_route_table" "tier" {
  for_each = toset(["public", "app", "db"])

  vpc_id = aws_vpc.this.id

  tags = { Name = "${var.resource_prefix}-${each.key}-rt" }
}

resource "aws_route" "public_default" {
  route_table_id         = aws_route_table.tier["public"].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route" "private_default" {
  for_each = toset(["app", "db"])

  route_table_id         = aws_route_table.tier[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.shared.id
}

resource "aws_route_table_association" "this" {
  for_each = local.subnets

  subnet_id      = aws_subnet.this[each.key].id
  route_table_id = aws_route_table.tier[each.value.tier].id
}
