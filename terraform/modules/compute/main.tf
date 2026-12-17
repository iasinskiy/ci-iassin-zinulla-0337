data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/arm64/hvm/ebs-gp3/ami-id"
}

data "aws_prefix_list" "s3" {
  name = "com.amazonaws.${var.aws_region}.s3"
}

locals {
  repo            = "${path.module}/../../.."
  server_ip       = cidrhost(var.server_subnet_cidr, 10)
  k3s_version     = "v1.34.10+k3s1"
  ecr_registry    = split("/", var.repository_url)[0]
  manifest_dir    = "${local.repo}/deploy/k8s"
  static_manifest = replace(file("${local.manifest_dir}/namespace.yaml"), "\r\n", "\n")
  app_manifest = templatefile("${local.manifest_dir}/app.yaml.tftpl", {
    image                   = "${var.repository_url}:${var.image_tag}"
    tag                     = var.image_tag
    owner                   = var.app_owner
    region                  = var.aws_region
    bucket                  = var.bucket_name
    postgres_ip             = var.postgres_ip
    node_port               = var.app_target_port
    password_min_length     = var.password_min_length
    password_require_symbol = var.password_require_symbol
  })
  policy_manifest = templatefile("${local.manifest_dir}/network-policy.yaml.tftpl", {
    postgres_ip         = var.postgres_ip
    clickhouse_ip       = var.clickhouse_ip
    public_subnet_cidrs = var.public_subnet_cidrs
    s3_cidrs            = sort(tolist(data.aws_prefix_list.s3.cidr_blocks))
  })
  node_environment = {
    AWS_DEFAULT_REGION  = var.aws_region
    PLATFORM_SECRET_ARN = var.platform_secret_arn
    K3S_VERSION         = local.k3s_version
    SERVER_IP           = local.server_ip
    ECR_REGISTRY        = local.ecr_registry
    CLICKHOUSE_IP       = var.clickhouse_ip
    APP_LOG_GROUP       = var.app_log_group_name
  }
  user_data = {
    for role in ["server", "agent"] : role => base64gzip(join("\n", concat(
      ["#!/bin/bash", "set -euo pipefail", "umask 077"],
      [for key, value in local.node_environment : "export ${key}=${jsonencode(value)}"],
      ["export NODE_ROLE=${role}"],
      role == "server" ? [
        "install -d -m 0700 /opt/bike-sharing",
        "cat > /opt/bike-sharing/namespace.yaml <<'M4_MANIFEST'\n${chomp(local.static_manifest)}\nM4_MANIFEST",
        "cat > /opt/bike-sharing/app.yaml <<'M4_MANIFEST'\n${chomp(local.app_manifest)}\nM4_MANIFEST",
        "cat > /opt/bike-sharing/network-policy.yaml <<'M4_MANIFEST'\n${chomp(local.policy_manifest)}\nM4_MANIFEST",
      ] : [],
      [
        "install -d -m 0755 /opt/bike-sharing",
        "cat > /opt/bike-sharing/ship-app-logs.py <<'M6_SHIPPER'\n${chomp(replace(file("${local.repo}/scripts/ship_app_logs.py"), "\r\n", "\n"))}\nM6_SHIPPER",
        "cat > /opt/bike-sharing/install-app-log-shipper.sh <<'M6_INSTALLER'\n${chomp(replace(file("${local.repo}/scripts/install_app_log_shipper.sh"), "\r\n", "\n"))}\nM6_INSTALLER",
        replace(file("${local.repo}/scripts/user_data_k3s.sh"), "\r\n", "\n"),
      ]
    )))
  }
}

resource "aws_launch_template" "node" {
  for_each = { server = "t4g.small", agent = "t4g.micro" }

  name_prefix            = "${var.resource_prefix}-k3s-${each.key}-"
  image_id               = data.aws_ssm_parameter.ubuntu.value
  instance_type          = each.value
  user_data              = local.user_data[each.key]
  vpc_security_group_ids = each.key == "agent" ? [var.security_group_ids.app] : null

  iam_instance_profile {
    name = var.instance_profile_name
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = each.key == "agent" ? 2 : 1
  }

  credit_specification {
    cpu_credits = "standard"
  }

  block_device_mappings {
    device_name = "/dev/sda1"
    ebs {
      encrypted             = true
      volume_type           = "gp3"
      volume_size           = 10
      delete_on_termination = true
    }
  }

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name    = "${var.resource_prefix}-k3s-${each.key}"
      Project = var.resource_prefix
    }
  }

  tag_specifications {
    resource_type = "volume"
    tags = {
      Name    = "${var.resource_prefix}-k3s-${each.key}-root"
      Project = var.resource_prefix
    }
  }
}

resource "aws_instance" "server" {
  subnet_id                   = var.subnet_ids.app["${var.aws_region}a"]
  private_ip                  = local.server_ip
  associate_public_ip_address = false
  vpc_security_group_ids      = [var.security_group_ids.app]

  tags = { Name = "${var.resource_prefix}-k3s-server" }

  launch_template {
    id = aws_launch_template.node["server"].id
    # Bootstrap runs on first boot. Update the workload with kubectl for an in-place rollout.
    version = aws_launch_template.node["server"].latest_version
  }

  lifecycle {
    ignore_changes = [launch_template[0].version, user_data]
  }
}

resource "aws_autoscaling_group" "agents" {
  name                = "${var.resource_prefix}-k3s-agents"
  min_size            = 2
  desired_capacity    = 2
  max_size            = 4
  vpc_zone_identifier = values(var.subnet_ids.app)
  target_group_arns   = [aws_lb_target_group.app.arn]
  enabled_metrics     = ["GroupInServiceInstances"]
  # Nodes without a local pod can be healthy members of the cluster.
  health_check_type = "EC2"

  launch_template {
    id      = aws_launch_template.node["agent"].id
    version = aws_launch_template.node["agent"].latest_version
  }

  lifecycle {
    ignore_changes = [desired_capacity]
  }
}
