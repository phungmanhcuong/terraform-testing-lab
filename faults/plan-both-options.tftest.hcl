# The offline plan again, now for both values of the option.
provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

variables {
  name = "orders-test"
}

run "with_the_option" {
  command = plan

  variables {
    orders_shape = true
  }
}

run "without_the_option" {
  command = plan
}
