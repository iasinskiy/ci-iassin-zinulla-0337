data "aws_partition" "current" {}

data "aws_iam_policy_document" "dlm_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["dlm.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "dlm" {
  name               = "${var.resource_prefix}-postgres-dlm"
  assume_role_policy = data.aws_iam_policy_document.dlm_trust.json
}

resource "aws_iam_role_policy_attachment" "dlm" {
  role       = aws_iam_role.dlm.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AWSDataLifecycleManagerServiceRole"
}

resource "aws_dlm_lifecycle_policy" "postgres" {
  description        = "${var.resource_prefix} PostgreSQL data snapshots"
  execution_role_arn = aws_iam_role.dlm.arn
  state              = "ENABLED"

  policy_details {
    resource_types = ["VOLUME"]
    target_tags    = { PostgresData = var.resource_prefix }

    schedule {
      name      = "${var.resource_prefix}-postgres-4h"
      copy_tags = true

      create_rule {
        interval      = 4
        interval_unit = "HOURS"
        times         = ["00:00"]
      }

      retain_rule {
        interval      = var.backup_retention_days
        interval_unit = "DAYS"
      }
    }
  }

  depends_on = [aws_iam_role_policy_attachment.dlm]
}
