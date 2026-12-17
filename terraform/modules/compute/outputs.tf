output "alb_url" {
  value = "https://${aws_lb.app.dns_name}"
}

output "server_instance_id" {
  value = aws_instance.server.id
}

output "server_instance_arn" {
  value = aws_instance.server.arn
}

output "target_group_arn" {
  value = aws_lb_target_group.app.arn
}

output "alb_arn_suffix" {
  value = aws_lb.app.arn_suffix
}

output "target_group_arn_suffix" {
  value = aws_lb_target_group.app.arn_suffix
}

output "agents_asg_name" {
  value = aws_autoscaling_group.agents.name
}
