mock_provider "aws" {
  mock_resource "aws_lambda_function" {
    defaults = { version = "7" }
  }
}

variables {
  name     = "shop-api"
  role_arn = "arn:aws:iam::111122223333:role/shop-api"
  release  = "two"
}

run "a_try_out_reaches_few_requests" {
  command = apply

  variables {
    stable_version = "6"
    try_percent    = 10
  }

  assert {
    condition     = aws_lambda_alias.live.function_version == "6" && one(aws_lambda_alias.live.routing_config).additional_version_weights == tomap({ "7" = 0.1 })
    error_message = "Version 6 must stay, and version 7 gets 10 percent."
  }
}

run "all_or_nothing_has_no_weights" {
  command = apply

  assert {
    condition     = aws_lambda_alias.live.function_version == "7" && length(aws_lambda_alias.live.routing_config) == 0
    error_message = "Without a try-out, everyone gets the newest version."
  }
}

run "callers_use_the_alias" {
  command = apply

  assert {
    condition     = aws_lambda_permission.api.qualifier == "live"
    error_message = "The API must be allowed to call the alias."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.errors.dimensions.Resource == "shop-api:live"
    error_message = "The alarm must watch the alias, so both versions."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.errors.threshold == 1 && aws_cloudwatch_metric_alarm.errors.comparison_operator == "GreaterThanOrEqualToThreshold"
    error_message = "The first error must raise the alarm."
  }
}

run "too_many_requests_for_a_try_out" {
  command = plan

  variables {
    try_percent = 90
  }

  expect_failures = [var.try_percent]
}
