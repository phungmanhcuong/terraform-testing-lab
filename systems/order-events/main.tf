# Orders arrive on an event bus. Rules decide which queue gets which order, and in which shape.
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
  description = "Name of the bus, and start of the other names"
  type        = string
}

variable "review_above" {
  description = "Orders above this amount are checked by a person"
  type        = number
  default     = 1000
}

locals {
  source = "shop.orders"
  rules = {
    billing   = { "detail-type" = ["order_paid"] }
    warehouse = { "detail-type" = ["order_paid"], detail = { physical = [true] } }
    review    = { "detail-type" = ["order_paid"], detail = { amount = [{ numeric = [">", var.review_above] }] } }
  }
}

resource "aws_cloudwatch_event_bus" "this" {
  name = var.name
}

resource "aws_cloudwatch_event_archive" "this" {
  name             = var.name
  event_source_arn = aws_cloudwatch_event_bus.this.arn
  retention_days   = 30
}

resource "aws_cloudwatch_event_rule" "this" {
  for_each       = local.rules
  name           = "${var.name}-${each.key}"
  event_bus_name = aws_cloudwatch_event_bus.this.name
  event_pattern  = jsonencode(merge({ source = [local.source] }, each.value))
}

resource "aws_sqs_queue" "this" {
  for_each                = local.rules
  name                    = "${var.name}-${each.key}"
  sqs_managed_sse_enabled = true
}

resource "aws_sqs_queue" "undelivered" {
  name                      = "${var.name}-undelivered"
  sqs_managed_sse_enabled   = true
  message_retention_seconds = 1209600
}

resource "aws_sqs_queue_policy" "this" {
  for_each  = local.rules
  queue_url = aws_sqs_queue.this[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sqs:SendMessage"
      Resource  = aws_sqs_queue.this[each.key].arn
      Principal = { Service = "events.amazonaws.com" }
      Condition = { ArnEquals = { "aws:SourceArn" = aws_cloudwatch_event_rule.this[each.key].arn } }
    }]
  })
}

resource "aws_cloudwatch_event_target" "this" {
  for_each       = local.rules
  rule           = aws_cloudwatch_event_rule.this[each.key].name
  event_bus_name = aws_cloudwatch_event_bus.this.name
  target_id      = each.key
  arn            = aws_sqs_queue.this[each.key].arn

  input_transformer {
    input_paths    = { id = "$.detail.id", amount = "$.detail.amount" }
    input_template = "{\"order\": \"<id>\", \"amount\": <amount>}"
  }

  dead_letter_config {
    arn = aws_sqs_queue.undelivered.arn
  }
}

output "bus" {
  description = "Send orders here"
  value       = aws_cloudwatch_event_bus.this.name
}

output "queues" {
  description = "Address of each queue"
  value       = { for k, q in aws_sqs_queue.this : k => q.url }
}
