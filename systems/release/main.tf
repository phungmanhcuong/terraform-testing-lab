# A new version of a function first gets a few requests, then all of them. Or it goes back.
terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.0"
    }
  }
}

variable "name" {
  description = "Name of the function"
  type        = string
}

variable "role_arn" {
  description = "Role of the function, made elsewhere"
  type        = string
}

variable "release" {
  description = "Name of the release that is in the code"
  type        = string
}

variable "stable_version" {
  description = "Version number that most requests use. Empty: the newest one"
  type        = string
  default     = null
}

variable "try_percent" {
  description = "How many percent of the requests try the newest version"
  type        = number
  default     = 0

  validation {
    condition     = var.try_percent >= 0 && var.try_percent <= 50
    error_message = "Try a new version with 0 to 50 percent."
  }
}

data "archive_file" "code" {
  type        = "zip"
  output_path = "${path.module}/code-${var.release}.zip"

  source {
    filename = "app.py"
    content  = "def handler(event, context):\n    return '${var.release}'\n"
  }
}

#trivy:ignore:AWS-0066
resource "aws_lambda_function" "this" {
  function_name    = var.name
  role             = var.role_arn
  runtime          = "python3.13"
  handler          = "app.handler"
  filename         = data.archive_file.code.output_path
  source_code_hash = data.archive_file.code.output_base64sha256
  publish          = true

  environment {
    variables = { RELEASE = var.release }
  }
}

locals {
  newest = aws_lambda_function.this.version
  stable = coalesce(var.stable_version, local.newest)
}

resource "aws_lambda_alias" "live" {
  name             = "live"
  function_name    = aws_lambda_function.this.function_name
  function_version = local.stable

  dynamic "routing_config" {
    for_each = var.try_percent > 0 ? [var.try_percent / 100] : []
    content {
      additional_version_weights = { (local.newest) = routing_config.value }
    }
  }
}

resource "aws_lambda_permission" "api" {
  statement_id  = "api"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this.function_name
  qualifier     = aws_lambda_alias.live.name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "arn:aws:execute-api:eu-west-1:111122223333:shop/*"
}

resource "aws_cloudwatch_metric_alarm" "errors" {
  alarm_name          = "${var.name}-errors"
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"

  dimensions = {
    FunctionName = var.name
    Resource     = "${var.name}:${aws_lambda_alias.live.name}"
  }
}

output "newest" {
  description = "Number of the newest version"
  value       = local.newest
}
