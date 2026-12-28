mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
}

variables {
  name       = "shop"
  account_id = "111122223333"
  tenants    = { acme = {}, zeta = { keep_days = 365 } }
}

run "two_customers" {
  command   = apply
  state_key = "shop"

  assert {
    condition     = length(distinct([for s in output.stores : s.table])) == 2 && length(distinct([for s in output.stores : s.bucket])) == 2
    error_message = "Two customers must not share a table or a bucket."
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this["zeta"].rule[0].expiration[0].days == 365 && aws_s3_bucket_lifecycle_configuration.this["acme"].rule[0].expiration[0].days == 30
    error_message = "Zeta keeps files for 365 days, everyone else for 30."
  }

  assert {
    condition     = alltrue([for b in aws_s3_bucket.this : !b.force_destroy])
    error_message = "Files of a customer must not be deleted together with the bucket."
  }
}

run "a_new_customer_changes_nothing_for_the_others" {
  command   = apply
  state_key = "shop"

  variables {
    tenants = { acme = {}, beta = {}, zeta = { keep_days = 365 } }
  }

  assert {
    condition     = output.table_arns["zeta"] == run.two_customers.table_arns["zeta"] && output.stores["zeta"] == run.two_customers.stores["zeta"]
    error_message = "Zeta got another table because beta was added."
  }
}

run "similar_names_stay_apart" {
  command = plan

  variables {
    tenants = { acme-eu = {}, acme-us = {} }
  }

  assert {
    condition     = length(distinct([for t in aws_dynamodb_table.this : t.name])) == 2
    error_message = "acme-eu and acme-us must not share a table."
  }
}

run "bad_customer_name_is_refused" {
  command = plan

  variables {
    tenants = { "Acme_1" = {} }
  }

  expect_failures = [var.tenants]
}
