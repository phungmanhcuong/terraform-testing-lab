# A simulated AWS on this computer (moto). run-systems.sh sets its address in AWS_ENDPOINT_URL.
provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  s3_use_path_style           = true
  skip_credentials_validation = true
  skip_metadata_api_check     = true
}

variables {
  name = "shop"
}

run "role" {
  command   = apply
  state_key = "role"

  module {
    source = "./tests/role"
  }
}

run "created" {
  command = apply

  variables {
    role_arn = run.role.arn
  }
}

run "orders_are_placed" {
  command = apply

  module {
    source = "./tests/probe"
  }

  variables {
    step = "order"
    with = merge(run.created.tables, { workflow = run.created.workflow_arn })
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
