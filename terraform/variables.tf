variable "environment" {
  description = "Environment name (dev, staging, prod)"
  type        = string
  default     = "dev"
}

variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "log_retention_days" {
  description = "CloudWatch log retention in days"
  type        = number
  default     = 30
}

variable "lambda_timeout" {
  description = "Lambda timeout in seconds"
  type        = number
  default     = 300
}

variable "lambda_memory" {
  description = "Lambda memory in MB"
  type        = number
  default     = 256
}

variable "scheduled_jobs" {
  description = "Map of scheduled jobs to create"
  type = map(object({
    description     = string
    schedule        = string # Cron or rate expression
    target_type     = string # lambda, step_function, or ecs
    target_arn      = string
    payload         = optional(map(any), {})
    enabled         = optional(bool, true)
    ecs_config = optional(object({
      cluster_arn        = string
      task_definition    = string
      subnet_ids         = list(string)
      security_group_ids = list(string)
      container_name     = optional(string, "app")
    }))
  }))
  default = {}
}

variable "file_watches" {
  description = "Map of file watches to monitor SFTP directories for new files"
  type = map(object({
    description    = string
    schedule       = string # How often to poll (e.g., "rate(5 minutes)")
    secret_name    = string # Secrets Manager secret for SFTP credentials
    path           = string # Directory to watch
    patterns       = list(string) # File patterns to match (e.g., ["*.csv", "VENDOR_*.txt"])
    trigger_job_id = string # Job ID to trigger when new file is found
    stable_seconds = optional(number, 60) # Wait for file to be stable before triggering
    enabled        = optional(bool, true)
  }))
  default = {}
}
