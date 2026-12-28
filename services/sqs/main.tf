# A queue for a Lambda function, with a second queue for messages that fail.
terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "name" {
  description = "Name of the queue"
  type        = string
}

variable "function_timeout" {
  description = "Timeout of the function in seconds"
  type        = number
  default     = 10
}

variable "fifo" {
  description = "Keep the order of messages"
  type        = bool
  default     = false
}

locals {
  suffix = var.fifo ? ".fifo" : ""
}

resource "aws_sqs_queue" "failed" {
  name                      = "${var.name}-failed${local.suffix}"
  fifo_queue                = var.fifo
  sqs_managed_sse_enabled   = true
  message_retention_seconds = 1209600 # 14 days, the longest
}

resource "aws_sqs_queue" "this" {
  name                       = "${var.name}${local.suffix}"
  fifo_queue                 = var.fifo
  sqs_managed_sse_enabled    = true
  message_retention_seconds  = 345600 # 4 days
  visibility_timeout_seconds = 6 * var.function_timeout

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.failed.arn
    maxReceiveCount     = 3
  })
}

output "arn" {
  description = "ARN of the queue"
  value       = aws_sqs_queue.this.arn
}
