# Example Terraform variables for the Lambda Scheduler
# Copy to terraform.tfvars and modify as needed

environment = "dev"
aws_region  = "us-east-1"

scheduled_jobs = {
  # Example: Lambda invocation
  "daily-report" = {
    description = "Generate daily sales report at 8 AM UTC"
    schedule    = "cron(0 8 * * ? *)"
    target_type = "lambda"
    target_arn  = "arn:aws:lambda:us-east-1:123456789012:function:report-generator"
    payload = {
      report_type = "daily"
      format      = "pdf"
    }
    enabled = true
  }

  # Example: Step Function execution
  "weekly-etl" = {
    description = "Run weekly ETL pipeline every Sunday at midnight"
    schedule    = "cron(0 0 ? * SUN *)"
    target_type = "step_function"
    target_arn  = "arn:aws:states:us-east-1:123456789012:stateMachine:etl-pipeline"
    payload = {
      mode = "full"
    }
    enabled = true
  }

  # Example: ECS task
  "hourly-sync" = {
    description = "Sync data every hour"
    schedule    = "rate(1 hour)"
    target_type = "ecs"
    target_arn  = "" # Not used for ECS, config in ecs_config
    ecs_config = {
      cluster_arn        = "arn:aws:ecs:us-east-1:123456789012:cluster/main"
      task_definition    = "arn:aws:ecs:us-east-1:123456789012:task-definition/sync:1"
      subnet_ids         = ["subnet-12345678", "subnet-87654321"]
      security_group_ids = ["sg-12345678"]
      container_name     = "sync-app"
    }
    payload = {
      source = "production"
    }
    enabled = true
  }

  # Example: SFTP file transfer
  # Transfers CSV files from source SFTP to destination SFTP every 15 minutes
  # Requires secrets in Secrets Manager: sftp/source-server and sftp/dest-server
  "sftp-file-sync" = {
    description = "Transfer files from source SFTP to destination SFTP"
    schedule    = "rate(15 minutes)"
    target_type = "lambda"
    # Use the SFTP transfer Lambda ARN - replace with actual ARN after deployment
    target_arn = "arn:aws:lambda:us-east-1:123456789012:function:sftp-transfer-dev"
    payload = {
      source = {
        secret_name = "sftp/source-server"
        path        = "/outbound"
        pattern     = "*.csv"
      }
      destination = {
        secret_name = "sftp/dest-server"
        path        = "/inbound"
      }
      delete_after_transfer = true
    }
    enabled = true
  }
}
