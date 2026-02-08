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
