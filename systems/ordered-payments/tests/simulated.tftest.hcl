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
  name = "payments"
}

run "created" {
  command = apply
}

run "payments_are_sent" {
  command = apply

  module {
    source = "./tests/probe"
  }

  variables {
    step = "pay"
    with = merge({ topic = run.created.topic_arn }, run.created.queues)
  }

  assert {
    condition     = output.found.ledger_ann == "ann-1,ann-2,ann-3" && output.found.ledger_bob == "bob-1"
    error_message = "The ledger needs each payment once, in order."
  }

  assert {
    condition     = output.found.mail_ann == "ann-1,ann-2,ann-3"
    error_message = "The mail system needs the same payments."
  }
}

run "a_payment_fails_again_and_again" {
  command = apply

  module {
    source = "./tests/probe"
  }

  variables {
    step = "fail"
    with = merge({ topic = run.created.topic_arn }, run.created.queues, run.created.failed_queues)
  }

  assert {
    condition     = output.found.tries == "3"
    error_message = "A payment must be tried 3 times."
  }

  assert {
    condition     = output.found.put_aside == "broken"
    error_message = "After that it must wait in the queue for failed payments."
  }
}
