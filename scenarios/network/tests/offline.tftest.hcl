# The real AWS provider, with fake keys.
provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

variables {
  name   = "shop"
  region = "eu-west-1"
  cidr   = "10.0.0.0/16"
}

run "aws_provider_accepts_the_plan" {
  command = plan
}
