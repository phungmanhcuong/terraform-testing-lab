# A simulated AWS on this computer (moto). run-scenarios.sh sets its address in AWS_ENDPOINT_URL.
# The keys are fake, so real AWS would refuse every request.
provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  s3_use_path_style           = true
  skip_credentials_validation = true
  skip_metadata_api_check     = true
}

variables {
  name = "orders"
  subscribers = {
    billing = ["order_paid"]
    search  = ["order_paid", "product_changed"]
  }
}

run "created" {
  command = apply
}

run "messages_arrive_in_the_right_queue" {
  command = apply

  module {
    source = "./tests/probe"
  }

  variables {
    topic_arn  = run.created.topic_arn
    queue_urls = run.created.queue_urls
  }

  assert {
    condition     = output.billing == "order_paid"
    error_message = "Billing must get the paid order only."
  }

  assert {
    condition     = output.search == "order_paid,product_changed"
    error_message = "Search must get both messages, unwrapped."
  }
}
