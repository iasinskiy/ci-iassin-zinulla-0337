locals {
  zones = sort(keys(var.subnet_cidrs_by_az))

  db_ingress = concat(
    [for i, az in local.zones : { number = 100 + i, cidr = var.subnet_cidrs_by_az[az].app, from = var.postgresql_port, to = var.postgresql_port, action = "allow" }],
    [for i, az in local.zones : { number = 110 + i, cidr = var.subnet_cidrs_by_az[az].app, from = var.clickhouse_port, to = var.clickhouse_port, action = "allow" }],
    [for i, az in local.zones : { number = 120 + i, cidr = var.subnet_cidrs_by_az[az].db, from = var.postgresql_port, to = var.postgresql_port, action = "allow" }],
    [for i, az in local.zones : { number = 130 + i, cidr = var.subnet_cidrs_by_az[az].db, from = 32768, to = 65535, action = "allow" }],
    [
      { number = 200, cidr = var.vpc_cidr, from = 0, to = 65535, action = "deny" },
      { number = 210, cidr = "0.0.0.0/0", from = 32768, to = 65535, action = "allow" }
    ]
  )

  db_egress = concat(
    # Flannel masquerading can map pod connections below the node's local ephemeral range.
    [for i, az in local.zones : { number = 100 + i, cidr = var.subnet_cidrs_by_az[az].app, from = 1024, to = 65535, action = "allow" }],
    [for i, az in local.zones : { number = 110 + i, cidr = var.subnet_cidrs_by_az[az].db, from = var.postgresql_port, to = var.postgresql_port, action = "allow" }],
    [for i, az in local.zones : { number = 120 + i, cidr = var.subnet_cidrs_by_az[az].db, from = 32768, to = 65535, action = "allow" }],
    [
      { number = 200, cidr = var.vpc_cidr, from = 0, to = 65535, action = "deny" },
      { number = 210, cidr = "0.0.0.0/0", from = 443, to = 443, action = "allow" }
    ]
  )
}

resource "aws_network_acl" "db" {
  vpc_id = aws_vpc.this.id

  tags = { Name = "${var.resource_prefix}-db-acl" }

  dynamic "ingress" {
    for_each = local.db_ingress

    content {
      rule_no    = ingress.value.number
      protocol   = "tcp"
      action     = ingress.value.action
      cidr_block = ingress.value.cidr
      from_port  = ingress.value.from
      to_port    = ingress.value.to
    }
  }

  dynamic "egress" {
    for_each = local.db_egress

    content {
      rule_no    = egress.value.number
      protocol   = "tcp"
      action     = egress.value.action
      cidr_block = egress.value.cidr
      from_port  = egress.value.from
      to_port    = egress.value.to
    }
  }
}

resource "aws_network_acl_association" "db" {
  for_each = var.subnet_cidrs_by_az

  subnet_id      = aws_subnet.this["db-${each.key}"].id
  network_acl_id = aws_network_acl.db.id
}
