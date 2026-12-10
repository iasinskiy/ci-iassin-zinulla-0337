output "bucket_name" {
  value = aws_s3_bucket.this.bucket
}

output "bucket_arn" {
  value = aws_s3_bucket.this.arn
}

output "platform_secret_arn" {
  value = aws_secretsmanager_secret.this["platform-secrets"].arn
}

output "database_secret_arn" {
  value = aws_secretsmanager_secret.this["database-secrets"].arn
}
