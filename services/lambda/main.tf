# A Lambda function with its log group. The IAM role is made elsewhere.
terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.7"
    }
  }
}

variable "name" {
  description = "Name of the function"
  type        = string
}

variable "role_arn" {
  description = "ARN of the role the function runs with"
  type        = string
}

variable "table" {
  description = "Table the function reads"
  type        = string
}

variable "memory" {
  description = "Memory in MB"
  type        = number
  default     = 256
}

data "archive_file" "code" {
  type                    = "zip"
  source_content          = "def handler(event, context):\n    return {'statusCode': 200}\n"
  source_content_filename = "app.py"
  output_path             = "${path.module}/app.zip"
}

resource "aws_cloudwatch_log_group" "this" {
  name              = "/aws/lambda/${var.name}"
  retention_in_days = 30
}

resource "aws_lambda_function" "this" {
  function_name    = var.name
  role             = var.role_arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "app.handler"
  filename         = data.archive_file.code.output_path
  source_code_hash = data.archive_file.code.output_base64sha256
  memory_size      = var.memory
  timeout          = 10

  environment {
    variables = {
      TABLE = var.table
    }
  }

  tracing_config {
    mode = "Active"
  }

  depends_on = [aws_cloudwatch_log_group.this]
}

output "invoke_arn" {
  description = "For API Gateway"
  value       = aws_lambda_function.this.invoke_arn
}
