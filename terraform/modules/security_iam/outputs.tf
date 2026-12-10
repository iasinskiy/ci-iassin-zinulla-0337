output "security_group_ids" {
  value = { for tier, group in aws_security_group.tier : tier => group.id }
}

output "instance_profile_names" {
  value = { for tier, profile in aws_iam_instance_profile.instance : tier => profile.name }
}
