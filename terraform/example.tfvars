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

# =============================================================================
# File Watches (SMA Resource Manager replacement)
# =============================================================================
# Monitor SFTP directories for new files and trigger jobs when files arrive

file_watches = {
  # Example: Watch for vendor files and trigger processing
  "vendor-files" = {
    description    = "Watch for new vendor CSV files"
    schedule       = "rate(5 minutes)"
    secret_name    = "sftp/vendor-server"
    path           = "/outbound"
    patterns       = ["VENDOR_*.csv", "VENDOR_*.txt"]
    trigger_job_id = "process-vendor-file"
    stable_seconds = 60 # Wait 60 seconds for file to finish uploading
    enabled        = true
  }

  # Example: Watch for bank statement files
  "bank-statements" = {
    description    = "Watch for daily bank statement files"
    schedule       = "rate(15 minutes)"
    secret_name    = "sftp/bank-server"
    path           = "/statements"
    patterns       = ["STMT_*.csv"]
    trigger_job_id = "import-bank-statement"
    stable_seconds = 120
    enabled        = true
  }

  # Example: Watch for member data exports
  "member-exports" = {
    description    = "Watch for member data export files from core"
    schedule       = "rate(10 minutes)"
    secret_name    = "sftp/core-system"
    path           = "/exports/members"
    patterns       = ["MEMBER_EXPORT_*.dat", "MEMBER_*.csv"]
    trigger_job_id = "process-member-export"
    stable_seconds = 300 # Large files, wait 5 minutes
    enabled        = true
  }
}
