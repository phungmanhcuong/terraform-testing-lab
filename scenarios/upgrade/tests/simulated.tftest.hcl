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
  name    = "shop"
  folders = ["invoices", "photos"]
}

run "version_1_exists" {
  command   = apply
  state_key = "shop"

  module {
    source = "./tests/version-1"
  }
}

run "data_is_written" {
  command   = apply
  state_key = "write"

  module {
    source = "./tests/probe"
  }

  variables {
    action = "write"
    table  = "shop-orders"
    bucket = "shop-invoices"
  }
}

run "version_2_is_applied" {
  command   = apply
  state_key = "shop"
}

run "data_is_still_there" {
  command   = apply
  state_key = "read"

  module {
    source = "./tests/probe"
  }

  variables {
    action = "read"
    table  = "shop-orders"
    bucket = "shop-invoices"
  }

  assert {
    condition     = output.found == "order-1,invoice"
    error_message = "The upgrade lost data."
  }
}

run "buckets_are_emptied_for_the_clean_up" {
  command   = apply
  state_key = "empty"

  module {
    source = "./tests/probe"
  }

  variables {
    action = "empty"
    table  = "shop-orders"
    bucket = "shop-invoices"
  }
}
