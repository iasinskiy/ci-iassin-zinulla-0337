locals {
  alb_dimensions    = { LoadBalancer = var.alb_arn_suffix }
  target_dimensions = merge(local.alb_dimensions, { TargetGroup = var.target_group_arn_suffix })
  cpu_alarms = {
    k3s-agents = { AutoScalingGroupName = var.agents_asg_name }
    pg-primary = { InstanceId = var.database_instance_ids.pg_primary }
  }
  alb_error_metrics = {
    target_errors = "HTTPCode_Target_5XX_Count"
    elb_errors    = "HTTPCode_ELB_5XX_Count"
  }
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "/aws/k3s/${var.resource_prefix}/app"
  retention_in_days = 14
}

resource "aws_cloudwatch_query_definition" "request_trace" {
  name            = "${var.resource_prefix}/Request trace"
  log_group_names = [aws_cloudwatch_log_group.app.name]
  query_string    = <<-QUERY
    fields @timestamp, request_id, method, path, status, duration_ms, @logStream
    | filter request_id = "REPLACE_WITH_REQUEST_ID"
    | sort @timestamp asc
  QUERY
}

resource "aws_cloudwatch_metric_alarm" "cpu" {
  for_each = var.enabled ? local.cpu_alarms : {}

  alarm_name          = "${var.resource_prefix}-${each.key}-cpu-high"
  alarm_description   = "Average EC2 CPU utilization over 80% in a five-minute period."
  namespace           = "AWS/EC2"
  metric_name         = "CPUUtilization"
  dimensions          = each.value
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 1
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "missing"
}

resource "aws_cloudwatch_metric_alarm" "alb_5xx" {
  count = var.enabled ? 1 : 0

  alarm_name          = "${var.resource_prefix}-alb-5xx-high"
  alarm_description   = "Combined target and load-balancer 5xx responses over 20 in one minute."
  evaluation_periods  = 1
  threshold           = 20
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"

  metric_query {
    id          = "total_errors"
    expression  = "target_errors + elb_errors"
    label       = "Combined 5xx per minute"
    return_data = true
  }

  dynamic "metric_query" {
    for_each = local.alb_error_metrics
    content {
      id          = metric_query.key
      return_data = false
      metric {
        namespace   = "AWS/ApplicationELB"
        metric_name = metric_query.value
        dimensions  = local.alb_dimensions
        stat        = "Sum"
        period      = 60
      }
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "unhealthy_hosts" {
  count = var.enabled ? 1 : 0

  alarm_name          = "${var.resource_prefix}-alb-unhealthy-hosts"
  alarm_description   = "At least one registered application target is unhealthy."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "UnHealthyHostCount"
  dimensions          = local.target_dimensions
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "missing"
}
