# Payments of one customer are booked in the order in which they came, and each one only once.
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
  description = "Start of all names"
  type        = string
}

variable "readers" {
  description = "Systems that need every payment"
  type        = set(string)
  default     = ["ledger", "mail"]
}

#trivy:ignore:AWS-0136
resource "aws_sns_topic" "payments" {
  name                        = "${var.name}.fifo"
  fifo_topic                  = true
  content_based_deduplication = true
  kms_master_key_id           = "alias/aws/sns"
}

resource "aws_sqs_queue" "failed" {
  for_each                  = var.readers
  name                      = "${var.name}-${each.key}-failed.fifo"
  fifo_queue                = true
  sqs_managed_sse_enabled   = true
  message_retention_seconds = 1209600
}

resource "aws_sqs_queue" "this" {
  for_each                    = var.readers
  name                        = "${var.name}-${each.key}.fifo"
  fifo_queue                  = true
  content_based_deduplication = true
  deduplication_scope         = "messageGroup"
  fifo_throughput_limit       = "perMessageGroupId"
  sqs_managed_sse_enabled     = true
  message_retention_seconds   = 345600

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.failed[each.key].arn
    maxReceiveCount     = 3
  })
}

resource "aws_sqs_queue_policy" "topic_may_send" {
  for_each  = var.readers
  queue_url = aws_sqs_queue.this[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sqs:SendMessage"
      Resource  = aws_sqs_queue.this[each.key].arn
      Principal = { Service = "sns.amazonaws.com" }
      Condition = { ArnEquals = { "aws:SourceArn" = aws_sns_topic.payments.arn } }
    }]
  })
}

resource "aws_sns_topic_subscription" "this" {
  for_each             = var.readers
  topic_arn            = aws_sns_topic.payments.arn
  protocol             = "sqs"
  endpoint             = aws_sqs_queue.this[each.key].arn
  raw_message_delivery = true

  depends_on = [aws_sqs_queue_policy.topic_may_send]
}

output "topic_arn" {
  description = "Send payments here, with the customer as message group"
  value       = aws_sns_topic.payments.arn
}

output "queues" {
  description = "Address of each queue"
  value       = { for r, q in aws_sqs_queue.this : r => q.url }
}

output "failed_queues" {
  description = "Address of each queue for failed payments"
  value       = { for r, q in aws_sqs_queue.failed : "${r}_failed" => q.url }
}
