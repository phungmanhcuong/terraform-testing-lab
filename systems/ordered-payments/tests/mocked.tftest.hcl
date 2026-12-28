mock_provider "aws" {
  mock_resource "aws_sqs_queue" {
    defaults = { arn = "arn:aws:sqs:eu-west-1:111122223333:invented.fifo" }
  }
  mock_resource "aws_sns_topic" {
    defaults = { arn = "arn:aws:sns:eu-west-1:111122223333:invented.fifo" }
  }
}

variables {
  name = "payments"
}

run "order_is_kept_all_the_way" {
  command = apply

  assert {
    condition     = aws_sns_topic.payments.fifo_topic && alltrue([for q in aws_sqs_queue.this : q.fifo_queue]) && alltrue([for q in aws_sqs_queue.failed : q.fifo_queue])
    error_message = "Topic, queues and failed queues must all keep the order."
  }

  assert {
    condition     = alltrue([for q in aws_sqs_queue.this : q.deduplication_scope == "messageGroup" && q.fifo_throughput_limit == "perMessageGroupId"])
    error_message = "One slow customer must not hold up the others."
  }
}

run "a_payment_is_booked_once" {
  command = apply

  assert {
    condition     = aws_sns_topic.payments.content_based_deduplication
    error_message = "The same payment twice must be dropped."
  }
}

run "failed_payments_stay_long_enough" {
  command = apply

  assert {
    condition     = alltrue([for r in var.readers : aws_sqs_queue.failed[r].message_retention_seconds > aws_sqs_queue.this[r].message_retention_seconds])
    error_message = "A failed payment must live longer than a normal one."
  }

  assert {
    condition     = alltrue([for q in aws_sqs_queue.this : jsondecode(q.redrive_policy).maxReceiveCount == 3])
    error_message = "One short error must not put a payment aside."
  }

  assert {
    condition     = length(aws_sqs_queue.failed) == length(var.readers)
    error_message = "Each reader needs an own queue for failed payments."
  }
}
