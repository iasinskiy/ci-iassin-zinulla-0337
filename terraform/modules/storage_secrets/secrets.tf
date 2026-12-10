locals {
  secret_fields = {
    "platform-secrets" = ["DB_PASSWORD", "CLICKHOUSE_PASSWORD", "SECRET_KEY", "K3S_TOKEN"]
    "database-secrets" = ["POSTGRES_ADMIN_PASSWORD", "POSTGRES_APP_RO_PASSWORD", "POSTGRES_REPLICATION_PASSWORD"]
  }
  long_secret_fields = toset(["SECRET_KEY", "K3S_TOKEN"])
}

ephemeral "random_password" "credential" {
  for_each = toset(flatten(values(local.secret_fields)))

  length      = contains(local.long_secret_fields, each.key) ? 48 : var.password_min_length
  special     = contains(local.long_secret_fields, each.key) ? false : var.password_require_symbol
  min_special = !contains(local.long_secret_fields, each.key) && var.password_require_symbol ? 1 : 0
  min_lower   = 1
  min_upper   = 1
  min_numeric = 1
}

resource "aws_secretsmanager_secret" "this" {
  for_each = local.secret_fields

  name                    = "${var.resource_prefix}/${each.key}"
  recovery_window_in_days = 0

  tags = { Name = "${var.resource_prefix}/${each.key}" }
}

resource "aws_secretsmanager_secret_version" "initial" {
  for_each = local.secret_fields

  secret_id = aws_secretsmanager_secret.this[each.key].id
  secret_string_wo = jsonencode(merge(
    { for name in each.value : name => ephemeral.random_password.credential[name].result },
    each.key == "platform-secrets" ? { CLICKHOUSE_USER = "analytics" } : {}
  ))
  secret_string_wo_version = 1
}
