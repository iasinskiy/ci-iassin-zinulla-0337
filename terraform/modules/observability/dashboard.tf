locals {
  charts = [
    {
      title   = "ALB requests and HTTP 5xx per minute"
      period  = 60
      stat    = "Sum"
      metrics = [for metric in concat(["RequestCount"], values(local.alb_error_metrics)) : ["AWS/ApplicationELB", metric, "LoadBalancer", var.alb_arn_suffix]]
    },
    {
      title   = "ALB response time (seconds)"
      period  = 60
      stat    = "p95"
      metrics = [["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", var.alb_arn_suffix]]
    },
    {
      title  = "ALB target health"
      period = 60
      stat   = "Maximum"
      metrics = [
        ["AWS/ApplicationELB", "HealthyHostCount", "LoadBalancer", var.alb_arn_suffix, "TargetGroup", var.target_group_arn_suffix, { stat = "Minimum" }],
        ["AWS/ApplicationELB", "UnHealthyHostCount", "LoadBalancer", var.alb_arn_suffix, "TargetGroup", var.target_group_arn_suffix],
      ]
    },
    {
      title   = "k3s agents in service"
      period  = 60
      stat    = "Average"
      metrics = [["AWS/AutoScaling", "GroupInServiceInstances", "AutoScalingGroupName", var.agents_asg_name]]
    },
    {
      title  = "EC2 CPU utilization (%)"
      period = 300
      stat   = "Average"
      metrics = concat(
        [["AWS/EC2", "CPUUtilization", "AutoScalingGroupName", var.agents_asg_name, { label = "k3s-agents (ASG)" }]],
        [for name, id in merge(var.database_instance_ids, { k3s-server = var.server_instance_id }) :
          ["AWS/EC2", "CPUUtilization", "InstanceId", id, { label = name }]
        ],
      )
    },
  ]
}

resource "aws_cloudwatch_dashboard" "project" {
  count = var.enabled ? 1 : 0

  dashboard_name = "${var.resource_prefix}-dashboard"
  dashboard_body = jsonencode({
    widgets = [for i, chart in local.charts : {
      type   = "metric"
      x      = i % 2 * 12
      y      = floor(i / 2) * 6
      width  = i == 4 ? 24 : 12
      height = 6
      properties = merge(chart, {
        region = var.aws_region
        view   = "timeSeries"
      })
    }]
  })
}
