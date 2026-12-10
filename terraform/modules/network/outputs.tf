output "vpc_id" {
  value = aws_vpc.this.id
}

output "subnet_ids" {
  value = {
    for tier in ["public", "app", "db"] : tier => {
      for az in keys(var.subnet_cidrs_by_az) : az => aws_subnet.this["${tier}-${az}"].id
    }
  }
}

output "route_table_ids" {
  value = { for tier, table in aws_route_table.tier : tier => table.id }
}

output "nat_gateway_id" {
  value = aws_nat_gateway.shared.id
}

output "db_network_acl_id" {
  value = aws_network_acl.db.id
}
