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
  name        = "shop"
  external_id = "agreed-text"
}

run "around" {
  command   = apply
  state_key = "around"

  module {
    source = "./tests/around"
  }
}

run "role_is_created" {
  command = apply

  variables {
    account_id    = run.around.account_id
    tool_role_arn = run.around.tool_role_arn
    boundary_arn  = run.around.boundary_arn
  }
}
