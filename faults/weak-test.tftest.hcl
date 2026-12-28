mock_provider "aws" {}
variables {
  name = "orders-test"
}
run "repeats_the_code" {
  command = plan
  assert {
    condition     = aws_dynamodb_table.this.deletion_protection_enabled == var.deletion_protection
    error_message = "wrong"
  }
}
