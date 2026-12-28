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

run "created" {
  command = apply
}

run "five_events_are_sent" {
  command = apply

  module {
    source = "./tests/probe"
  }

  variables {
    step = "send"
    with = merge({ bus = run.created.bus }, run.created.queues)
  }

  assert {
    condition     = output.found.billing == "big=2000,edge=1000,small=20"
    error_message = "Billing needs every paid order, with its amount."
  }

  assert {
    condition     = output.found.warehouse == "edge=1000,small=20"
    error_message = "The warehouse needs paid orders with something to send."
  }

  assert {
    condition     = output.found.review == "big=2000"
    error_message = "Only orders above 1000 are reviewed."
  }

  assert {
    condition     = output.found.archived == "5"
    error_message = "The archive must keep all five events."
  }
}
