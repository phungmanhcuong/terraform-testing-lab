mock_provider "aws" {}

variables {
  name = "orders-test"
}

# 1. Safe defaults
run "table_is_protected_by_default" {
  command = plan

  assert {
    condition     = aws_dynamodb_table.this.deletion_protection_enabled
    error_message = "A new table must refuse deletion by default."
  }
}

# 2. The option changes what it should
run "plain_table_has_no_index" {
  command = plan

  assert {
    condition     = length(aws_dynamodb_table.this.global_secondary_index) == 0
    error_message = "A plain table must have no index."
  }
}

run "orders_shape_adds_index_and_recovery" {
  command = plan

  variables {
    orders_shape = true
  }

  assert {
    condition     = one(aws_dynamodb_table.this.global_secondary_index).name == "status-index"
    error_message = "The orders shape needs the status index."
  }

  assert {
    condition     = aws_dynamodb_table.this.point_in_time_recovery[0].enabled
    error_message = "The orders shape needs point-in-time recovery."
  }
}

# 3. Bad input is refused
run "upper_case_name_is_refused" {
  command = plan

  variables {
    name = "Orders_Table"
  }

  expect_failures = [var.name]
}

# 4. A value AWS would create, replaced by a fixed one
run "index_arn_covers_only_this_table" {
  command = apply

  override_resource {
    target = aws_dynamodb_table.this
    values = {
      arn = "arn:aws:dynamodb:eu-west-1:111122223333:table/orders-test"
    }
  }

  assert {
    condition     = output.index_arn == "arn:aws:dynamodb:eu-west-1:111122223333:table/orders-test/index/*"
    error_message = "The index ARN must cover this table's indexes only."
  }
}

# 5. One run uses the result of an earlier run
run "copy_gets_its_own_name" {
  command = plan

  variables {
    name = "${run.index_arn_covers_only_this_table.name}-copy"
  }

  assert {
    condition     = output.name == "orders-test-copy"
    error_message = "The copy must be named after the first table."
  }
}
