data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/arm64/hvm/ebs-gp3/ami-id"
}

locals {
  nodes = {
    pg_primary = {
      az = "${var.aws_region}a", host = 10, type = "t4g.small", sg = "postgresql", root_gb = 10
    }
    pg_replica = {
      az = "${var.aws_region}b", host = 10, type = "t4g.micro", sg = "postgresql", root_gb = 10
    }
    clickhouse = {
      az = "${var.aws_region}a", host = 11, type = "t4g.small", sg = "clickhouse", root_gb = 12
    }
  }

  postgres_nodes = { for name, node in local.nodes : name => node if node.sg == "postgresql" }
  addresses      = { for name, node in local.nodes : name => cidrhost(var.subnet_cidrs_by_az[node.az].db, node.host) }
  app_cidrs      = [for subnet in var.subnet_cidrs_by_az : subnet.app]
  repo           = "${path.module}/../../.."

  bootstrap_assets = {
    "passwordcheck.c"            = "scripts/postgres/passwordcheck.c"
    "postgres_roles.sql"         = "scripts/postgres/postgres_roles.sql"
    "postgres_schema.sql"        = "app/sql/bike_sharing_postgresql.sql"
    "pg_backup.sh"               = "scripts/postgres/pg_backup.sh"
    "counts.sql"                 = "scripts/postgres/pg_counts.sql"
    "pg_backup_restore_drill.sh" = "scripts/drills/pg_backup_restore_drill.sh"
    "pg_failover_drill.sh"       = "scripts/drills/pg_failover_drill.sh"
  }
  assets = {
    for filename, source in merge(local.bootstrap_assets, { "clickhouse_schema.sql" = "app/sql/bike_sharing_clickhouse.sql" }) :
    filename => replace(file("${local.repo}/${source}"), "\r\n", "\n")
  }

  node_config = {
    for name, node in local.nodes : name => {
      AWS_DEFAULT_REGION  = var.aws_region
      PROJECT             = var.resource_prefix
      NODE_ROLE           = name
      NODE_IP             = local.addresses[name]
      PRIMARY_IP          = local.addresses.pg_primary
      REPLICA_IP          = local.addresses.pg_replica
      APP_CIDRS           = join(" ", local.app_cidrs)
      POSTGRES_PORT       = tostring(var.postgresql_port)
      CLICKHOUSE_PORT     = tostring(var.clickhouse_port)
      BACKUP_BUCKET       = var.bucket_name
      DATABASE_SECRET_ARN = var.database_secret_arn
      PLATFORM_SECRET_ARN = var.platform_secret_arn
    }
  }

  user_data = {
    for name, node in local.nodes : name => base64gzip(join("\n", concat(
      ["#!/bin/bash", "set -euo pipefail", "umask 077"],
      [for key, value in local.node_config[name] : "export ${key}=${jsonencode(value)}"],
      node.sg == "postgresql" ? ["export DATA_VOLUME_ID=${aws_ebs_volume.postgres[name].id}"] : [],
      ["install -d -m 0700 /opt/project-bootstrap"],
      [for asset in node.sg == "postgresql" ? sort(keys(local.bootstrap_assets)) : ["clickhouse_schema.sql"] :
        "cat > /opt/project-bootstrap/${asset} <<'BOOTSTRAP_ASSET'\n${chomp(local.assets[asset])}\nBOOTSTRAP_ASSET"
      ],
      [replace(file("${local.repo}/scripts/user_data_db_common.sh"), "\r\n", "\n")],
      node.sg == "postgresql" ? [replace(file("${local.repo}/scripts/postgres/bootstrap.sh"), "\r\n", "\n")] : [],
      [replace(file("${local.repo}/scripts/user_data_${name}.sh"), "\r\n", "\n")]
    )))
  }
}

resource "aws_launch_template" "database" {
  for_each = local.nodes

  name_prefix            = "${var.resource_prefix}-${replace(each.key, "_", "-")}-"
  image_id               = data.aws_ssm_parameter.ubuntu.value
  instance_type          = each.value.type
  user_data              = local.user_data[each.key]
  update_default_version = true

  iam_instance_profile {
    name = var.db_instance_profile_name
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  credit_specification {
    cpu_credits = "standard"
  }

  block_device_mappings {
    device_name = "/dev/sda1"

    ebs {
      encrypted             = true
      volume_size           = each.value.root_gb
      volume_type           = "gp3"
      delete_on_termination = true
    }
  }

  tag_specifications {
    resource_type = "volume"
    tags = {
      Name    = "${var.resource_prefix}-${replace(each.key, "_", "-")}-root"
      Project = var.resource_prefix
    }
  }

  tags = { Name = "${var.resource_prefix}-${replace(each.key, "_", "-")}" }
}

resource "aws_instance" "database" {
  for_each = local.nodes

  launch_template {
    id      = aws_launch_template.database[each.key].id
    version = aws_launch_template.database[each.key].latest_version
  }

  subnet_id                   = var.db_subnet_ids[each.value.az]
  private_ip                  = local.addresses[each.key]
  associate_public_ip_address = false
  vpc_security_group_ids      = [var.security_group_ids[each.value.sg]]

  tags = { Name = "${var.resource_prefix}-${replace(each.key, "_", "-")}" }

  lifecycle {
    # A new bootstrap revision is used for new instances. Existing databases need a planned migration.
    ignore_changes = [launch_template[0].version]
  }
}

resource "aws_ebs_volume" "postgres" {
  for_each = local.postgres_nodes

  availability_zone = each.value.az
  size              = 10
  type              = "gp3"
  encrypted         = true

  tags = {
    Name         = "${var.resource_prefix}-${replace(each.key, "_", "-")}-data"
    PostgresData = var.resource_prefix
  }
}

resource "aws_volume_attachment" "postgres" {
  for_each = local.postgres_nodes

  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.postgres[each.key].id
  instance_id = aws_instance.database[each.key].id
}
