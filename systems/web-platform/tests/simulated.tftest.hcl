# A simulated AWS on this computer (moto). run-systems.sh sets its address in AWS_ENDPOINT_URL.
provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  s3_use_path_style           = true
  skip_credentials_validation = true
  skip_metadata_api_check     = true
}

# The simulator does not know the tags of this one, and the provider would ask for them without end.
override_resource {
  target = aws_appautoscaling_target.app
}

variables {
  name  = "shop"
  image = "111122223333.dkr.ecr.eu-west-1.amazonaws.com/shop:1"
  roles = { start = "arn:aws:iam::111122223333:role/start", app = "arn:aws:iam::111122223333:role/app" }
}

run "network" {
  command   = apply
  state_key = "network"

  module {
    source = "./tests/network"
  }
}

run "created" {
  command = apply

  variables {
    network         = run.network.network
    certificate_arn = run.network.certificate_arn
  }
}

run "a_request_is_followed" {
  command = apply

  module {
    source = "./tests/probe"
  }

  variables {
    step = "follow"
    with = { address = run.created.address, private = join(",", run.network.network.private_subnets) }
  }

  assert {
    condition     = output.found.http == "redirect to HTTPS"
    error_message = "HTTP must lead to HTTPS."
  }

  assert {
    condition     = output.found.way == "443 > balancer > app:8080 > table shop-orders"
    error_message = "A request does not get from the load balancer to the table."
  }

  assert {
    condition     = output.found.direct == "closed"
    error_message = "The containers can be reached without the load balancer."
  }
}
