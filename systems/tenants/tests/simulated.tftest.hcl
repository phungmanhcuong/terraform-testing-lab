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
  name       = "shop"
  account_id = "123456789012"
}

run "two_customers" {
  command   = apply
  state_key = "shop"

  variables {
    tenants = { acme = {}, zeta = {} }
  }
}

run "both_write_something" {
  command   = apply
  state_key = "write"

  module {
    source = "./tests/probe"
  }

  variables {
    step = "write"
    with = { for t, s in run.two_customers.stores : t => jsonencode(s) }
  }
}

run "beta_comes_in_between" {
  command   = apply
  state_key = "shop"

  variables {
    tenants = { acme = {}, beta = {}, zeta = {} }
  }
}

run "everyone_finds_only_the_own_data" {
  command   = apply
  state_key = "read"

  module {
    source = "./tests/probe"
  }

  variables {
    step = "read"
    with = { for t, s in run.beta_comes_in_between.stores : t => jsonencode(s) }
  }

  assert {
    condition     = output.found == tomap({ acme = "acme acme", beta = "none none", zeta = "zeta zeta" })
    error_message = "A new customer mixed up or deleted the data of the others."
  }
}
