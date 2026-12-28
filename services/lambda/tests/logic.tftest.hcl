mock_provider "aws" {}

variables {
  name     = "orders"
  role_arn = "arn:aws:iam::111122223333:role/orders"
  table    = "orders-table"
}

run "function_gets_its_settings" {
  command = plan

  assert {
    condition     = aws_lambda_function.this.role == var.role_arn && aws_lambda_function.this.environment[0].variables.TABLE == "orders-table"
    error_message = "The function must use the given role and table."
  }
}

run "logs_go_to_the_group_we_manage_and_expire" {
  command = plan

  assert {
    condition     = aws_cloudwatch_log_group.this.name == "/aws/lambda/orders"
    error_message = "Lambda writes to /aws/lambda/<function name>, so the group needs this name."
  }

  assert {
    condition     = aws_cloudwatch_log_group.this.retention_in_days == 30
    error_message = "Logs must be deleted after 30 days."
  }
}

run "new_code_is_deployed" {
  command = plan

  assert {
    condition     = aws_lambda_function.this.source_code_hash == data.archive_file.code.output_base64sha256
    error_message = "Without the hash, Terraform does not see that the code changed."
  }
}
