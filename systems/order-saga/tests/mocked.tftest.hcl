mock_provider "aws" {}

variables {
  name     = "shop"
  role_arn = "arn:aws:iam::111122223333:role/workflow"
}

run "every_step_that_takes_something_can_be_undone" {
  command = apply

  assert {
    condition     = one(jsondecode(output.definition).States.TakeMoney.Catch).Next == "ReturnStock" && jsondecode(output.definition).States.ReturnStock.Next == "Refuse"
    error_message = "If the payment fails, the stock must come back."
  }

  assert {
    condition     = jsondecode(output.definition).States.TakeStock.Parameters.ExpressionAttributeValues == jsondecode(output.definition).States.ReturnStock.Parameters.ExpressionAttributeValues
    error_message = "What comes back must be as much as was taken."
  }
}

run "nothing_goes_below_zero" {
  command = apply

  assert {
    condition     = alltrue([for s in ["TakeStock", "TakeMoney"] : try(jsondecode(output.definition).States[s].Parameters.ConditionExpression, "") == "amount >= :n"])
    error_message = "Stock and money must not go below zero."
  }
}

run "an_order_runs_once" {
  command = apply

  assert {
    condition     = try(jsondecode(output.definition).States.Register.Parameters.ConditionExpression, "") == "attribute_not_exists(id)"
    error_message = "The same order must not run twice."
  }
}

run "it_always_ends" {
  command = apply

  assert {
    condition     = try(jsondecode(output.definition).TimeoutSeconds, 99999) <= 300
    error_message = "The workflow needs a time limit."
  }

  assert {
    condition     = jsondecode(output.definition).States[jsondecode(output.definition).States.Refuse.Next].Type == "Fail"
    error_message = "A refused order must end as failed, so that alarms see it."
  }
}
