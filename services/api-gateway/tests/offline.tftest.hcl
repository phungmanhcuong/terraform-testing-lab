# The real AWS provider checks the plan. Fake keys: nothing is sent to AWS.
provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

run "aws_provider_accepts_the_plan" {
  command = plan

  variables {
    name                = "orders"
    function_name       = "orders"
    function_invoke_arn = "arn:aws:apigateway:eu-west-1:lambda:path/2015-03-31/functions/arn:aws:lambda:eu-west-1:111122223333:function:orders/invocations"
  }
}
