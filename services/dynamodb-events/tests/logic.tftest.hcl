mock_provider "aws" {
  override_during = plan

  mock_resource "aws_dynamodb_table" {
    defaults = { stream_arn = "arn:aws:dynamodb:eu-west-1:111122223333:table/orders/stream/2026-01-01T00:00:00.000" }
  }
}

variables {
  name                    = "orders"
  function_name           = "orders"
  failed_events_queue_arn = "arn:aws:sqs:eu-west-1:111122223333:orders-failed"
}

run "stream_has_old_and_new_values" {
  command = plan

  assert {
    condition     = aws_dynamodb_table.this.stream_view_type == "NEW_AND_OLD_IMAGES"
    error_message = "The function needs the old and the new values."
  }
}

run "items_expire" {
  command = plan

  assert {
    condition     = one(aws_dynamodb_table.this.ttl).enabled && one(aws_dynamodb_table.this.ttl).attribute_name == "expires_at"
    error_message = "The application writes the expiry time to expires_at."
  }
}

run "only_new_items_start_the_function" {
  command = plan

  assert {
    condition     = jsondecode(one(one(aws_lambda_event_source_mapping.this.filter_criteria).filter).pattern) == { eventName = ["INSERT"] }
    error_message = "The filter must be eventName = INSERT, with this spelling."
  }
}

run "one_bad_item_does_not_block_the_stream" {
  command = plan

  assert {
    condition     = aws_lambda_event_source_mapping.this.maximum_retry_attempts == 3
    error_message = "Without a limit, one bad item blocks the stream until it expires."
  }

  assert {
    condition     = try(aws_lambda_event_source_mapping.this.destination_config[0].on_failure[0].destination_arn, "") == var.failed_events_queue_arn
    error_message = "Failed changes must go to the queue."
  }
}
