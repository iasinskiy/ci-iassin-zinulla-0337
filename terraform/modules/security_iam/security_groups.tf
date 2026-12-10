locals {
  https_port       = 443
  public_alb_ports = toset(["80", "443"])

  tier_ingress = {
    app-target = { source = "alb", target = "app", port = var.app_target_port, protocol = "tcp" }
    postgres   = { source = "app", target = "postgresql", port = var.postgresql_port, protocol = "tcp" }
    clickhouse = { source = "app", target = "clickhouse", port = var.clickhouse_port, protocol = "tcp" }

    postgres-replication = { source = "postgresql", target = "postgresql", port = var.postgresql_port, protocol = "tcp" }
    k3s-api              = { source = "app", target = "app", port = 6443, protocol = "tcp" }
    k3s-kubelet          = { source = "app", target = "app", port = 10250, protocol = "tcp" }
    k3s-vxlan            = { source = "app", target = "app", port = 8472, protocol = "udp" }
  }
}

resource "aws_security_group" "tier" {
  for_each = toset(["alb", "app", "postgresql", "clickhouse"])

  name_prefix = "${var.resource_prefix}-${each.key}-"
  description = "Traffic policy for the ${each.key} tier"
  vpc_id      = var.vpc_id

  tags = { Name = "${var.resource_prefix}-${each.key}" }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "public_alb" {
  for_each = local.public_alb_ports

  security_group_id = aws_security_group.tier["alb"].id
  description       = "Public ALB listener"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = tonumber(each.key)
  to_port           = tonumber(each.key)

  tags = { Name = "${var.resource_prefix}-alb-${each.key}-ingress" }
}

resource "aws_vpc_security_group_ingress_rule" "tier" {
  for_each = local.tier_ingress

  security_group_id            = aws_security_group.tier[each.value.target].id
  referenced_security_group_id = aws_security_group.tier[each.value.source].id
  description                  = each.key
  ip_protocol                  = each.value.protocol
  from_port                    = each.value.port
  to_port                      = each.value.port

  tags = { Name = "${var.resource_prefix}-${each.key}-ingress" }
}

resource "aws_vpc_security_group_egress_rule" "tier" {
  for_each = local.tier_ingress

  security_group_id            = aws_security_group.tier[each.value.source].id
  referenced_security_group_id = aws_security_group.tier[each.value.target].id
  description                  = each.key
  ip_protocol                  = each.value.protocol
  from_port                    = each.value.port
  to_port                      = each.value.port

  tags = { Name = "${var.resource_prefix}-${each.key}-egress" }
}

resource "aws_vpc_security_group_egress_rule" "https" {
  for_each = toset(["app", "postgresql", "clickhouse"])

  security_group_id = aws_security_group.tier[each.key].id
  description       = "HTTPS for AWS APIs and external package sources"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = local.https_port
  to_port           = local.https_port

  tags = { Name = "${var.resource_prefix}-${each.key}-https-egress" }
}
