# A simulated AWS on this computer (moto). run-systems.sh sets its address in AWS_ENDPOINT_URL.
provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  s3_use_path_style           = true
  skip_credentials_validation = true
  skip_metadata_api_check     = true
}

# The simulator cannot check a workflow, and the provider asks for that before it creates one.
# So the test starts the same definition itself, and the simulator carries out each step.
override_resource {
  target = aws_sfn_state_machine.this
}

variables {
  name     = "shop"
  role_arn = "arn:aws:iam::111122223333:role/workflow"
}

run "created" {
  command = apply
}

run "orders_are_placed" {
  command = apply

  module {
    source = "./tests/probe"
  }

  variables {
    step = "order"
    with = merge(run.created.tables, { definition = run.created.definition, role = "arn:aws:iam::111122223333:role/workflow" })
  }

  assert {
    condition     = output.found.good == "SUCCEEDED confirmed, stock 7, money 70"
    error_message = "A good order takes 3 pieces and 30 of the money."
  }

  assert {
    condition     = output.found.same_order_again == "FAILED confirmed, stock 7, money 70"
    error_message = "The same order must not take stock or money again."
  }

  assert {
    condition     = output.found.no_stock == "FAILED refused, stock 7, money 70"
    error_message = "Without enough stock, nothing may change."
  }

  assert {
    condition     = output.found.no_money == "FAILED refused, stock 7, money 70"
    error_message = "Without enough money, the stock must come back."
  }
}
