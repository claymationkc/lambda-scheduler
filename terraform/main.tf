terraform {
  required_version = ">= 1.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = ">= 2.0"
    }
    null = {
      source  = "hashicorp/null"
      version = ">= 3.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "lambda-scheduler"
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}

data "aws_caller_identity" "current" {}

# S3 bucket for job configurations
resource "aws_s3_bucket" "config" {
  bucket = "lambda-scheduler-configs-${var.environment}-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket_versioning" "config" {
  bucket = aws_s3_bucket.config.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "config" {
  bucket = aws_s3_bucket.config.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "config" {
  bucket = aws_s3_bucket.config.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# CloudWatch log group
resource "aws_cloudwatch_log_group" "scheduler" {
  name              = "/aws/lambda/scheduler-${var.environment}"
  retention_in_days = var.log_retention_days
}

# IAM role for Lambda
resource "aws_iam_role" "scheduler" {
  name = "lambda-scheduler-${var.environment}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
      }
    ]
  })
}

# Basic Lambda execution policy
resource "aws_iam_role_policy_attachment" "lambda_basic" {
  role       = aws_iam_role.scheduler.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# Custom policy for scheduler
resource "aws_iam_role_policy" "scheduler" {
  name = "scheduler-policy"
  role = aws_iam_role.scheduler.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject"
        ]
        Resource = "${aws_s3_bucket.config.arn}/*"
      },
      {
        Effect = "Allow"
        Action = [
          "lambda:InvokeFunction"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "states:StartExecution"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ecs:RunTask"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "iam:PassRole"
        ]
        Resource = "*"
        Condition = {
          StringLike = {
            "iam:PassedToService" = "ecs-tasks.amazonaws.com"
          }
        }
      }
    ]
  })
}

# Package Lambda code
data "archive_file" "scheduler" {
  type        = "zip"
  source_dir  = "${path.module}/../lambda/scheduler"
  output_path = "${path.module}/.terraform/lambda-scheduler.zip"
}

# Lambda function
resource "aws_lambda_function" "scheduler" {
  function_name    = "scheduler-${var.environment}"
  role             = aws_iam_role.scheduler.arn
  handler          = "handler.handler"
  runtime          = "python3.12"
  timeout          = var.lambda_timeout
  memory_size      = var.lambda_memory
  filename         = data.archive_file.scheduler.output_path
  source_code_hash = data.archive_file.scheduler.output_base64sha256

  environment {
    variables = {
      CONFIG_BUCKET = aws_s3_bucket.config.bucket
      ENVIRONMENT   = var.environment
    }
  }

  depends_on = [
    aws_cloudwatch_log_group.scheduler,
    aws_iam_role_policy.scheduler
  ]
}

# EventBridge rules for scheduled jobs
resource "aws_cloudwatch_event_rule" "jobs" {
  for_each = var.scheduled_jobs

  name                = "scheduler-${each.key}"
  description         = each.value.description
  schedule_expression = each.value.schedule
  is_enabled          = each.value.enabled
}

resource "aws_cloudwatch_event_target" "jobs" {
  for_each = var.scheduled_jobs

  rule      = aws_cloudwatch_event_rule.jobs[each.key].name
  target_id = "scheduler-lambda"
  arn       = aws_lambda_function.scheduler.arn

  input = jsonencode({
    job_id = each.key
  })
}

resource "aws_lambda_permission" "jobs" {
  for_each = var.scheduled_jobs

  statement_id  = "AllowEventBridge-${each.key}"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.scheduler.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.jobs[each.key].arn
}

# Upload job configs to S3
resource "aws_s3_object" "job_configs" {
  for_each = var.scheduled_jobs

  bucket = aws_s3_bucket.config.bucket
  key    = "jobs/${each.key}.json"

  content = jsonencode({
    job_id      = each.key
    description = each.value.description
    target_type = each.value.target_type
    target_arn  = each.value.target_arn
    payload     = each.value.payload
    enabled     = each.value.enabled
    ecs_config  = each.value.ecs_config
  })

  content_type = "application/json"
}

# =============================================================================
# SFTP Transfer Lambda
# =============================================================================

resource "aws_cloudwatch_log_group" "sftp_transfer" {
  name              = "/aws/lambda/sftp-transfer-${var.environment}"
  retention_in_days = var.log_retention_days
}

resource "aws_iam_role" "sftp_transfer" {
  name = "sftp-transfer-${var.environment}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "sftp_transfer_basic" {
  role       = aws_iam_role.sftp_transfer.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "sftp_transfer" {
  name = "sftp-transfer-policy"
  role = aws_iam_role.sftp_transfer.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = "arn:aws:secretsmanager:${var.aws_region}:${data.aws_caller_identity.current.account_id}:secret:sftp/*"
      }
    ]
  })
}

# Build SFTP Lambda with dependencies using null_resource
# Note: Requires Docker for building paramiko dependencies
resource "null_resource" "sftp_transfer_build" {
  triggers = {
    source_hash = filemd5("${path.module}/../lambda/sftp-transfer/handler.py")
    req_hash    = filemd5("${path.module}/../lambda/sftp-transfer/requirements.txt")
  }

  provisioner "local-exec" {
    command = <<-EOT
      cd ${path.module}/../lambda/sftp-transfer && \
      pip install -r requirements.txt -t ./package --upgrade && \
      cp handler.py ./package/
    EOT
  }
}

data "archive_file" "sftp_transfer" {
  type        = "zip"
  source_dir  = "${path.module}/../lambda/sftp-transfer/package"
  output_path = "${path.module}/.terraform/lambda-sftp-transfer.zip"

  depends_on = [null_resource.sftp_transfer_build]
}

resource "aws_lambda_function" "sftp_transfer" {
  function_name    = "sftp-transfer-${var.environment}"
  role             = aws_iam_role.sftp_transfer.arn
  handler          = "handler.handler"
  runtime          = "python3.12"
  timeout          = 600
  memory_size      = 512
  filename         = data.archive_file.sftp_transfer.output_path
  source_code_hash = data.archive_file.sftp_transfer.output_base64sha256

  environment {
    variables = {
      ENVIRONMENT = var.environment
    }
  }

  depends_on = [
    aws_cloudwatch_log_group.sftp_transfer,
    aws_iam_role_policy.sftp_transfer,
    null_resource.sftp_transfer_build
  ]
}

# =============================================================================
# File Watcher Lambda (SMA Resource Manager replacement)
# =============================================================================

# DynamoDB table to track seen files
resource "aws_dynamodb_table" "seen_files" {
  name         = "file-watcher-seen-files-${var.environment}"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "watch_id"
  range_key    = "file_id"

  attribute {
    name = "watch_id"
    type = "S"
  }

  attribute {
    name = "file_id"
    type = "S"
  }

  ttl {
    attribute_name = "ttl"
    enabled        = true
  }
}

resource "aws_cloudwatch_log_group" "file_watcher" {
  name              = "/aws/lambda/file-watcher-${var.environment}"
  retention_in_days = var.log_retention_days
}

resource "aws_iam_role" "file_watcher" {
  name = "file-watcher-${var.environment}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "file_watcher_basic" {
  role       = aws_iam_role.file_watcher.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "file_watcher" {
  name = "file-watcher-policy"
  role = aws_iam_role.file_watcher.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = "arn:aws:secretsmanager:${var.aws_region}:${data.aws_caller_identity.current.account_id}:secret:sftp/*"
      },
      {
        Effect = "Allow"
        Action = [
          "dynamodb:GetItem",
          "dynamodb:PutItem",
          "dynamodb:Query"
        ]
        Resource = aws_dynamodb_table.seen_files.arn
      },
      {
        Effect   = "Allow"
        Action   = ["lambda:InvokeFunction"]
        Resource = aws_lambda_function.scheduler.arn
      }
    ]
  })
}

resource "null_resource" "file_watcher_build" {
  triggers = {
    source_hash = filemd5("${path.module}/../lambda/file-watcher/handler.py")
    req_hash    = filemd5("${path.module}/../lambda/file-watcher/requirements.txt")
  }

  provisioner "local-exec" {
    command = <<-EOT
      cd ${path.module}/../lambda/file-watcher && \
      pip install -r requirements.txt -t ./package --upgrade && \
      cp handler.py ./package/
    EOT
  }
}

data "archive_file" "file_watcher" {
  type        = "zip"
  source_dir  = "${path.module}/../lambda/file-watcher/package"
  output_path = "${path.module}/.terraform/lambda-file-watcher.zip"

  depends_on = [null_resource.file_watcher_build]
}

resource "aws_lambda_function" "file_watcher" {
  function_name    = "file-watcher-${var.environment}"
  role             = aws_iam_role.file_watcher.arn
  handler          = "handler.handler"
  runtime          = "python3.12"
  timeout          = 300
  memory_size      = 256
  filename         = data.archive_file.file_watcher.output_path
  source_code_hash = data.archive_file.file_watcher.output_base64sha256

  environment {
    variables = {
      ENVIRONMENT        = var.environment
      SEEN_FILES_TABLE   = aws_dynamodb_table.seen_files.name
      SCHEDULER_FUNCTION = aws_lambda_function.scheduler.function_name
    }
  }

  depends_on = [
    aws_cloudwatch_log_group.file_watcher,
    aws_iam_role_policy.file_watcher,
    null_resource.file_watcher_build
  ]
}

# EventBridge rules for file watches
resource "aws_cloudwatch_event_rule" "file_watches" {
  for_each = var.file_watches

  name                = "file-watch-${each.key}"
  description         = each.value.description
  schedule_expression = each.value.schedule
  is_enabled          = each.value.enabled
}

resource "aws_cloudwatch_event_target" "file_watches" {
  for_each = var.file_watches

  rule      = aws_cloudwatch_event_rule.file_watches[each.key].name
  target_id = "file-watcher-lambda"
  arn       = aws_lambda_function.file_watcher.arn

  input = jsonencode({
    watches = [
      {
        watch_id       = each.key
        secret_name    = each.value.secret_name
        path           = each.value.path
        patterns       = each.value.patterns
        trigger_job_id = each.value.trigger_job_id
        stable_seconds = each.value.stable_seconds
      }
    ]
  })
}

resource "aws_lambda_permission" "file_watches" {
  for_each = var.file_watches

  statement_id  = "AllowEventBridge-${each.key}"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.file_watcher.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.file_watches[each.key].arn
}
