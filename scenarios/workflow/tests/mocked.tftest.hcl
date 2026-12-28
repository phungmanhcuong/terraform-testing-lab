mock_provider "aws" {}

variables {
  name     = "order"
  role_arn = "arn:aws:iam::111122223333:role/order"
  function_arns = {
    reserve = "arn:aws:lambda:eu-west-1:111122223333:function:reserve"
    pay     = "arn:aws:lambda:eu-west-1:111122223333:function:pay"
    ship    = "arn:aws:lambda:eu-west-1:111122223333:function:ship"
    undo    = "arn:aws:lambda:eu-west-1:111122223333:function:undo"
  }
}

run "every_step_exists_and_is_used" {
  command = plan

  assert {
    condition     = length(setsubtract(toset(concat([jsondecode(aws_sfn_state_machine.this.definition).StartAt], [for s in values(jsondecode(aws_sfn_state_machine.this.definition).States) : s.Next if can(s.Next)], flatten([for s in values(jsondecode(aws_sfn_state_machine.this.definition).States) : [for c in s.Catch : c.Next] if can(s.Catch)]))), keys(jsondecode(aws_sfn_state_machine.this.definition).States))) == 0
    error_message = "A step leads to a step that does not exist."
  }

  assert {
    condition     = length(setsubtract(keys(jsondecode(aws_sfn_state_machine.this.definition).States), toset(concat([jsondecode(aws_sfn_state_machine.this.definition).StartAt], [for s in values(jsondecode(aws_sfn_state_machine.this.definition).States) : s.Next if can(s.Next)], flatten([for s in values(jsondecode(aws_sfn_state_machine.this.definition).States) : [for c in s.Catch : c.Next] if can(s.Catch)]))))) == 0
    error_message = "A step is never used."
  }
}

run "failed_payment_undoes_the_reservation" {
  command = plan

  assert {
    condition     = try(jsondecode(aws_sfn_state_machine.this.definition).States.Pay.Catch[0].Next, "") == "Undo" && try(jsondecode(aws_sfn_state_machine.this.definition).States.Pay.Catch[0].ErrorEquals, []) == ["States.ALL"]
    error_message = "Every error of the payment must lead to Undo."
  }

  assert {
    condition     = try(jsondecode(aws_sfn_state_machine.this.definition).States.Undo.Next, "") == "OrderFailed" && jsondecode(aws_sfn_state_machine.this.definition).States.OrderFailed.Type == "Fail"
    error_message = "After Undo the order must end as failed."
  }
}

run "no_step_waits_forever" {
  command = plan

  assert {
    condition     = alltrue([for s in values(jsondecode(aws_sfn_state_machine.this.definition).States) : can(s.TimeoutSeconds) if s.Type == "Task"])
    error_message = "A task without a time limit can wait for one year."
  }
}

run "payment_is_not_done_twice" {
  command = plan

  assert {
    condition     = alltrue([for r in try(jsondecode(aws_sfn_state_machine.this.definition).States.Pay.Retry, []) : !contains(r.ErrorEquals, "States.ALL") && !contains(r.ErrorEquals, "States.Timeout")])
    error_message = "After an unclear error the payment may already be done: do not repeat it."
  }

  assert {
    condition     = aws_sfn_state_machine.this.type == "STANDARD"
    error_message = "Only STANDARD runs each step once."
  }
}
