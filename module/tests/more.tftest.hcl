# A second set of mocked tests: options in both directions, the edges of the name rule, and a later change.
mock_provider "aws" {}

variables {
  name = "orders-test"
}

# 1. Every option works in both directions
run "protection_can_be_turned_off" {
  command = plan

  variables {
    deletion_protection = false
  }

  assert {
    condition     = !aws_dynamodb_table.this.deletion_protection_enabled
    error_message = "deletion_protection = false must reach the table."
  }
}

run "plain_table_has_no_extras" {
  command = plan

  assert {
    condition     = !aws_dynamodb_table.this.stream_enabled && !aws_dynamodb_table.this.point_in_time_recovery[0].enabled
    error_message = "A plain table must have no stream and no recovery."
  }
}

run "orders_stream_has_old_and_new_values" {
  command = plan

  variables {
    orders_shape = true
  }

  assert {
    condition     = aws_dynamodb_table.this.stream_enabled && aws_dynamodb_table.this.stream_view_type == "NEW_AND_OLD_IMAGES"
    error_message = "The orders stream must carry the old and the new values."
  }

  assert {
    condition     = one(aws_dynamodb_table.this.global_secondary_index).projection_type == "KEYS_ONLY"
    error_message = "The index must copy the keys only: a full copy costs more."
  }
}

# 2. The edges of the name rule: 3 and 63 characters are good, 2 and 64 are not
run "shortest_name_is_accepted" {
  command = plan

  variables {
    name = "abc"
  }
}

run "longest_name_is_accepted" {
  command = plan

  variables {
    name = "a23456789012345678901234567890123456789012345678901234567890123"
  }
}

run "too_short_name_is_refused" {
  command = plan

  variables {
    name = "ab"
  }

  expect_failures = [var.name]
}

run "too_long_name_is_refused" {
  command = plan

  variables {
    name = "a234567890123456789012345678901234567890123456789012345678901234"
  }

  expect_failures = [var.name]
}

run "name_starting_with_a_digit_is_refused" {
  command = plan

  variables {
    name = "1-orders"
  }

  expect_failures = [var.name]
}

# 3. A later change of an existing table
run "plain_table_exists" {
  command = apply
}

run "recovery_can_be_turned_on_later" {
  command = plan

  variables {
    orders_shape = true
  }

  assert {
    condition     = aws_dynamodb_table.this.point_in_time_recovery[0].enabled
    error_message = "Recovery must be turned on for a table that already exists."
  }
}
