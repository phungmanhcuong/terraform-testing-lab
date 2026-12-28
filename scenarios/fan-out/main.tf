# One topic, several queues. Each queue gets only the message types it asked for.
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
  description = "Name of the topic, and start of the queue names"
  type        = string
}

variable "subscribers" {
  description = "Queue name and the message types it wants"
  type        = map(list(string))
}

# The AWS key is enough here. An own KMS key costs extra.
#trivy:ignore:AWS-0136
resource "aws_sns_topic" "this" {
  name              = var.name
  kms_master_key_id = "alias/aws/sns"
}

resource "aws_sqs_queue" "failed" {
  for_each                  = var.subscribers
  name                      = "${var.name}-${each.key}-failed"
  sqs_managed_sse_enabled   = true
  message_retention_seconds = 1209600
}

resource "aws_sqs_queue" "this" {
  for_each                = var.subscribers
  name                    = "${var.name}-${each.key}"
  sqs_managed_sse_enabled = true

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.failed[each.key].arn
    maxReceiveCount     = 3
  })
}

resource "aws_sqs_queue_policy" "topic_may_send" {
  for_each  = var.subscribers
  queue_url = aws_sqs_queue.this[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sqs:SendMessage"
      Resource  = aws_sqs_queue.this[each.key].arn
      Principal = { Service = "sns.amazonaws.com" }
      Condition = { ArnEquals = { "aws:SourceArn" = aws_sns_topic.this.arn } }
    }]
  })
}

resource "aws_sns_topic_subscription" "this" {
  for_each             = var.subscribers
  topic_arn            = aws_sns_topic.this.arn
  protocol             = "sqs"
  endpoint             = aws_sqs_queue.this[each.key].arn
  raw_message_delivery = true
  filter_policy        = jsonencode({ type = each.value })

  depends_on = [aws_sqs_queue_policy.topic_may_send]
}

output "topic_arn" {
  description = "Send messages here, with the attribute type"
  value       = aws_sns_topic.this.arn
}

output "queue_urls" {
  description = "Address of each queue"
  value       = { for k, q in aws_sqs_queue.this : k => q.url }
}
