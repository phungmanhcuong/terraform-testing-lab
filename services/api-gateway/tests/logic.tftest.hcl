mock_provider "aws" {
  override_during = plan # the invented values below are already known in a plan

  mock_resource "aws_apigatewayv2_api" {
    defaults = { id = "a1b2c3", execution_arn = "arn:aws:execute-api:eu-west-1:111122223333:a1b2c3" }
  }
  mock_resource "aws_apigatewayv2_integration" {
    defaults = { id = "int1" }
  }
}

variables {
  name                = "orders"
  function_name       = "orders"
  function_invoke_arn = "arn:aws:apigateway:eu-west-1:lambda:path/2015-03-31/functions/arn:aws:lambda:eu-west-1:111122223333:function:orders/invocations"
}

run "route_needs_a_signed_request" {
  command = plan

  assert {
    condition     = aws_apigatewayv2_route.get_item.route_key == "GET /items/{id}" && aws_apigatewayv2_route.get_item.target == "integrations/int1"
    error_message = "GET /items/{id} must go to the function."
  }

  assert {
    condition     = aws_apigatewayv2_route.get_item.authorization_type == "AWS_IAM"
    error_message = "The route must not be open to everyone."
  }
}

run "changes_go_live_and_traffic_is_limited" {
  command = plan

  assert {
    condition     = aws_apigatewayv2_stage.default.auto_deploy
    error_message = "Without auto_deploy a new route does not go live."
  }

  assert {
    condition     = one(aws_apigatewayv2_stage.default.default_route_settings).throttling_rate_limit == 10
    error_message = "The API needs a request limit."
  }
}

run "only_this_route_may_call_the_function" {
  command = plan

  assert {
    condition     = aws_lambda_permission.api.principal == "apigateway.amazonaws.com"
    error_message = "API Gateway must be allowed to call the function."
  }

  assert {
    condition     = aws_lambda_permission.api.source_arn == "arn:aws:execute-api:eu-west-1:111122223333:a1b2c3/*/GET/items/{id}"
    error_message = "Only this route may call the function."
  }
}
