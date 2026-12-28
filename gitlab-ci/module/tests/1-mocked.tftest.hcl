# The values of this deployment (from -var), with a mocked AWS.
mock_provider "aws" {
  mock_data "aws_iam_role" {
    defaults = { assume_role_policy = "lambda.amazonaws.com" }
  }
  mock_data "aws_iam_principal_policy_simulation" {
    defaults = { all_allowed = true }
  }
}

run "values_are_accepted" {
  command = plan
}
