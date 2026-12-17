output "app_log_group_name" {
  value = aws_cloudwatch_log_group.app.name
}

output "resources" {
  value = {
    dashboard_name = one(aws_cloudwatch_dashboard.project[*].dashboard_name)
    log_group_name = aws_cloudwatch_log_group.app.name
    alarm_names = sort(concat(
      [for alarm in aws_cloudwatch_metric_alarm.cpu : alarm.alarm_name],
      aws_cloudwatch_metric_alarm.alb_5xx[*].alarm_name,
      aws_cloudwatch_metric_alarm.unhealthy_hosts[*].alarm_name,
    ))
    request_trace_query = aws_cloudwatch_query_definition.request_trace.name
  }
}
