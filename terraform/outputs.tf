output "config_bucket_name" {
  description = "S3 bucket for job configurations"
  value       = aws_s3_bucket.config.bucket
}

output "config_bucket_arn" {
  description = "S3 bucket ARN for job configurations"
  value       = aws_s3_bucket.config.arn
}

output "scheduler_function_name" {
  description = "Scheduler Lambda function name"
  value       = aws_lambda_function.scheduler.function_name
}

output "scheduler_function_arn" {
  description = "Scheduler Lambda function ARN"
  value       = aws_lambda_function.scheduler.arn
}

output "scheduler_role_arn" {
  description = "Scheduler Lambda IAM role ARN"
  value       = aws_iam_role.scheduler.arn
}

output "event_rule_arns" {
  description = "Map of job IDs to EventBridge rule ARNs"
  value       = { for k, v in aws_cloudwatch_event_rule.jobs : k => v.arn }
}

output "sftp_transfer_function_name" {
  description = "SFTP Transfer Lambda function name"
  value       = aws_lambda_function.sftp_transfer.function_name
}

output "sftp_transfer_function_arn" {
  description = "SFTP Transfer Lambda function ARN"
  value       = aws_lambda_function.sftp_transfer.arn
}

output "file_watcher_function_name" {
  description = "File Watcher Lambda function name"
  value       = aws_lambda_function.file_watcher.function_name
}

output "file_watcher_function_arn" {
  description = "File Watcher Lambda function ARN"
  value       = aws_lambda_function.file_watcher.arn
}

output "seen_files_table_name" {
  description = "DynamoDB table for tracking seen files"
  value       = aws_dynamodb_table.seen_files.name
}

output "file_watch_rule_arns" {
  description = "Map of file watch IDs to EventBridge rule ARNs"
  value       = { for k, v in aws_cloudwatch_event_rule.file_watches : k => v.arn }
}
