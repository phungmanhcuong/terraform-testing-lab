mock_provider "aws" {
  override_during = plan
}

override_resource {
  target          = aws_sqs_queue.failed
  override_during = plan
  values          = { arn = "arn:aws:sqs:eu-west-1:111122223333:orders-failed" }
}

variables {
  name = "orders"
}

run "failed_messages_are_kept" {
  command = plan

  assert {
    condition     = jsondecode(aws_sqs_queue.this.redrive_policy) == { deadLetterTargetArn = "arn:aws:sqs:eu-west-1:111122223333:orders-failed", maxReceiveCount = 3 }
    error_message = "After 3 tries a message must go to the queue for failed messages."
  }

  assert {
    condition     = aws_sqs_queue.failed.message_retention_seconds > aws_sqs_queue.this.message_retention_seconds
    error_message = "Failed messages must be kept longer than normal ones: the age counts from the first queue."
  }
}

run "message_is_hidden_while_the_function_works" {
  command = plan

  variables {
    function_timeout = 30
  }

  assert {
    condition     = aws_sqs_queue.this.visibility_timeout_seconds >= 180
    error_message = "AWS advises at least 6 times the function timeout, or messages are handled twice."
  }
}

run "messages_are_encrypted" {
  command = plan

  assert {
    condition     = aws_sqs_queue.this.sqs_managed_sse_enabled && aws_sqs_queue.failed.sqs_managed_sse_enabled
    error_message = "Both queues must be encrypted."
  }
}
