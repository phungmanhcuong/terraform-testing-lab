# Calls the function once.
terraform {
  required_providers {
    aws = { source = "hashicorp/aws" }
  }
}

variable "function_name" {
  type = string
}

data "aws_lambda_invocation" "call" {
  function_name = var.function_name
  input         = "{}"
}

output "found" {
  value = jsondecode(data.aws_lambda_invocation.call.result).found
}
