# The module's own rules, with a mocked AWS. No login, no cost.
mock_provider "aws" {
  mock_data "aws_iam_role" {
    defaults = { assume_role_policy = "{\"Principal\":{\"Service\":\"lambda.amazonaws.com\"}}" }
  }
  mock_data "aws_iam_principal_policy_simulation" {
    defaults = { all_allowed = true }
  }
}

variables {
  name            = "tftest-ci-logic"
  lambda_role_arn = "arn:aws:iam::111122223333:role/made-by-hand"
}

run "function_uses_the_given_role" {
  command = plan

  assert {
    condition     = aws_lambda_function.writer.role == "arn:aws:iam::111122223333:role/made-by-hand"
    error_message = "The function must run with the role it was given."
  }
}

run "role_name_without_arn_is_refused" {
  command = plan

  variables {
    lambda_role_arn = "made-by-hand"
  }

  expect_failures = [var.lambda_role_arn]
}

run "user_arn_is_refused" {
  command = plan

  variables {
    lambda_role_arn = "arn:aws:iam::111122223333:user/someone"
  }

  expect_failures = [var.lambda_role_arn]
}

run "good_role_passes_the_check" {
  command = apply

  variables {
    check_role = true
  }

  assert {
    condition     = data.aws_iam_role.lambda[0].name == "made-by-hand"
    error_message = "The check must look at the role from the ARN."
  }
}

run "role_that_trusts_ec2_is_refused" {
  command = plan

  variables {
    check_role = true
  }

  override_data {
    target = data.aws_iam_role.lambda
    values = { assume_role_policy = "{\"Principal\":{\"Service\":\"ec2.amazonaws.com\"}}" }
  }

  expect_failures = [aws_lambda_function.writer]
}

run "role_without_table_access_is_refused" {
  command = plan

  variables {
    check_role = true
  }

  override_data {
    target = data.aws_iam_principal_policy_simulation.lambda
    values = { all_allowed = false }
  }

  expect_failures = [aws_lambda_function.writer]
}
