# The real AWS provider checks the plan. Fake keys, but not fully offline:
# for a domain the provider asks AWS for compatible versions. AWS refuses (403) and the plan goes on.
provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

run "aws_provider_accepts_the_plan" {
  command = plan

  variables {
    name            = "orders"
    client_role_arn = "arn:aws:iam::111122223333:role/orders"
    nodes           = 2
  }
}
