# Real AWS. Checks only what AWS can answer: is it created, and does it work?
# Defaults, names and rules are the job of the mocked tests.
provider "aws" {
  region = "us-east-1"
  default_tags {
    tags = { purpose = "terraform-testing-lab" }
  }
}

variable "name" { # given on the command line, new for each run
  type = string
}

variables {
  deletion_protection = false # or the clean-up fails
}

run "orders_table_is_created" {
  command = apply

  variables {
    orders_shape = true
  }

  assert {
    condition     = startswith(output.index_arn, "arn:aws:dynamodb:us-east-1:")
    error_message = "The index ARN is not a DynamoDB ARN."
  }
}

run "item_is_found_through_the_index" {
  command = apply

  module {
    source = "./tests/probe"
  }

  variables {
    table = run.orders_table_is_created.name
  }

  assert {
    condition     = output.found == "order-1"
    error_message = "The item was not found through the status index."
  }
}

run "plain_table_is_created" {
  command   = apply
  state_key = "plain"

  variables {
    name = "${var.name}-plain"
  }
}
