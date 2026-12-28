mock_provider "aws" {
  mock_resource "aws_sqs_queue" {
    defaults = { arn = "arn:aws:sqs:eu-west-1:111122223333:invented" }
  }
  mock_resource "aws_cloudwatch_event_bus" {
    defaults = { arn = "arn:aws:events:eu-west-1:111122223333:event-bus/invented" }
  }
  mock_resource "aws_cloudwatch_event_rule" {
    defaults = { arn = "arn:aws:events:eu-west-1:111122223333:rule/invented" }
  }
}

variables {
  name = "shop"
}

run "only_real_paid_orders_are_used" {
  command = apply

  assert {
    condition     = alltrue([for r in aws_cloudwatch_event_rule.this : jsondecode(r.event_pattern).source == ["shop.orders"]])
    error_message = "Every rule must check where the event comes from."
  }

  assert {
    condition     = alltrue([for r in aws_cloudwatch_event_rule.this : jsondecode(r.event_pattern)["detail-type"] == ["order_paid"]])
    error_message = "Only paid orders may start work."
  }

  assert {
    condition     = alltrue([for r in aws_cloudwatch_event_rule.this : r.event_bus_name == "shop"])
    error_message = "The rules must listen to our own bus."
  }
}

run "nothing_gets_lost" {
  command = apply

  assert {
    condition     = alltrue([for t in aws_cloudwatch_event_target.this : try(t.dead_letter_config[0].arn, "") == aws_sqs_queue.undelivered.arn])
    error_message = "Orders that cannot be delivered must be kept."
  }

  assert {
    condition     = try(jsondecode(aws_cloudwatch_event_archive.this.event_pattern), null) == null
    error_message = "The archive must keep every event."
  }
}

run "only_our_rule_may_send" {
  command = apply

  assert {
    condition     = alltrue([for p in aws_sqs_queue_policy.this : can(jsondecode(p.policy).Statement[0].Condition.ArnEquals["aws:SourceArn"])])
    error_message = "The queue must accept messages from its own rule only."
  }
}
