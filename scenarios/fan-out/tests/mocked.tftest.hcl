mock_provider "aws" {
  override_during = plan

  mock_resource "aws_sns_topic" {
    defaults = { arn = "arn:aws:sns:eu-west-1:111122223333:orders" }
  }
}

override_resource {
  target          = aws_sqs_queue.this["billing"]
  override_during = plan
  values          = { arn = "arn:aws:sqs:eu-west-1:111122223333:billing", id = "billing" }
}

override_resource {
  target          = aws_sqs_queue.this["search"]
  override_during = plan
  values          = { arn = "arn:aws:sqs:eu-west-1:111122223333:search", id = "search" }
}

override_resource {
  target          = aws_sqs_queue.failed["billing"]
  override_during = plan
  values          = { arn = "arn:aws:sqs:eu-west-1:111122223333:billing-failed", id = "billing-failed" }
}

override_resource {
  target          = aws_sqs_queue.failed["search"]
  override_during = plan
  values          = { arn = "arn:aws:sqs:eu-west-1:111122223333:search-failed", id = "search-failed" }
}

variables {
  name = "orders"
  subscribers = {
    billing = ["order_paid"]
    search  = ["order_paid", "product_changed"]
  }
}

run "each_queue_gets_its_own_types" {
  command = plan

  assert {
    condition     = jsondecode(aws_sns_topic_subscription.this["billing"].filter_policy) == { type = ["order_paid"] }
    error_message = "Billing wants paid orders only."
  }

  assert {
    condition     = alltrue([for k, s in aws_sns_topic_subscription.this : s.endpoint == "arn:aws:sqs:eu-west-1:111122223333:${k}"])
    error_message = "Each subscription must go to its own queue."
  }

  assert {
    condition     = alltrue([for s in aws_sns_topic_subscription.this : s.raw_message_delivery])
    error_message = "The reader expects the plain message."
  }
}

run "failed_messages_stay_separate" {
  command = plan

  assert {
    condition     = alltrue([for k, q in aws_sqs_queue.this : jsondecode(q.redrive_policy).deadLetterTargetArn == "arn:aws:sqs:eu-west-1:111122223333:${k}-failed"])
    error_message = "Each queue needs its own queue for failed messages."
  }
}

run "only_our_topic_may_send" {
  command = plan

  assert {
    condition     = alltrue([for p in aws_sqs_queue_policy.topic_may_send : try(jsondecode(p.policy).Statement[0].Condition.ArnEquals["aws:SourceArn"], "") == "arn:aws:sns:eu-west-1:111122223333:orders"])
    error_message = "Without the condition any topic in any account may send."
  }
}
