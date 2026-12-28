# The real provider with fake keys: nothing is sent to AWS. So the role cannot be looked up here.
provider "aws" {
  region                      = "us-east-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

run "provider_accepts_the_plan" {
  command = plan

  variables {
    check_role = false
  }
}
