mock_provider "aws" {}

variables {
  name    = "shop"
  folders = ["invoices", "photos"]
}

run "version_1_exists" {
  command   = apply
  state_key = "shop"

  module {
    source = "./tests/version-1"
  }
}

run "version_2_keeps_everything" {
  command   = apply
  state_key = "shop"

  assert {
    condition     = output.table_arn == run.version_1_exists.table_arn
    error_message = "The table was deleted and made again: all orders are lost."
  }

  assert {
    condition     = output.bucket_ids == run.version_1_exists.bucket_ids
    error_message = "A bucket was deleted and made again."
  }
}

run "recovery_stays_on" {
  command   = plan
  state_key = "shop"

  assert {
    condition     = aws_dynamodb_table.orders.point_in_time_recovery[0].enabled
    error_message = "The upgrade must not turn recovery off."
  }
}
