# One Lambda function that writes an item to one DynamoDB table.
# Its IAM role is made by hand, before Terraform, and comes in as a fixed ARN. This module creates no IAM.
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
  description = "Name of the function and the table"
  type        = string
  validation {
    condition     = can(regex("^tftest-ci-[a-z0-9-]{1,50}$", var.name))
    error_message = "name must start with tftest-ci-, the only names the pipeline role may manage."
  }
}

variable "lambda_role_arn" {
  description = "ARN of the hand-made role the function runs with"
  type        = string
  validation {
    condition     = can(regex("^arn:aws:iam::[0-9]{12}:role/.+$", var.lambda_role_arn))
    error_message = "lambda_role_arn must be a role ARN: arn:aws:iam::<account>:role/<name>."
  }
}

variable "check_role" {
  description = "Look at the role during plan. The pipeline role then needs iam:GetRole and iam:SimulatePrincipalPolicy for it"
  type        = bool
  default     = false
}

variable "region" {
  description = "AWS region of the table"
  type        = string
  default     = "us-east-1"
}

locals {
  table_arn = "arn:aws:dynamodb:${var.region}:${split(":", var.lambda_role_arn)[4]}:table/${var.name}"
}

data "aws_iam_role" "lambda" {
  count = var.check_role ? 1 : 0
  name  = reverse(split("/", var.lambda_role_arn))[0]
}

data "aws_iam_principal_policy_simulation" "lambda" {
  count             = var.check_role ? 1 : 0
  policy_source_arn = var.lambda_role_arn
  action_names      = ["dynamodb:PutItem", "dynamodb:GetItem"]
  resource_arns     = [local.table_arn]
}

data "archive_file" "code" {
  type        = "zip"
  source_file = "${path.module}/src/handler.py"
  output_path = "${path.module}/handler.zip"
}

resource "aws_dynamodb_table" "items" {
  name         = var.name
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "pk"

  attribute {
    name = "pk"
    type = "S"
  }
}

resource "aws_cloudwatch_log_group" "lambda" {
  name              = "/aws/lambda/${var.name}"
  retention_in_days = 1
}

resource "aws_lambda_function" "writer" {
  function_name    = var.name
  role             = var.lambda_role_arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "handler.handler"
  filename         = data.archive_file.code.output_path
  source_code_hash = data.archive_file.code.output_base64sha256
  timeout          = 10

  environment {
    variables = { TABLE = aws_dynamodb_table.items.name }
  }

  depends_on = [aws_cloudwatch_log_group.lambda]

  lifecycle {
    precondition {
      condition     = alltrue([for r in data.aws_iam_role.lambda : strcontains(r.assume_role_policy, "lambda.amazonaws.com")])
      error_message = "The role does not trust Lambda. Ask its owner to add lambda.amazonaws.com to the trust policy."
    }
    precondition {
      condition     = alltrue([for s in data.aws_iam_principal_policy_simulation.lambda : s.all_allowed])
      error_message = "The role may not read and write the table. Ask its owner to allow dynamodb:PutItem and dynamodb:GetItem."
    }
  }
}

output "function_name" {
  description = "Name of the function"
  value       = aws_lambda_function.writer.function_name
}
