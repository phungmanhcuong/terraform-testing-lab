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
  name          = "shop"
  account_id    = "111122223333"
  tool_role_arn = "arn:aws:iam::444455556666:role/tool"
  external_id   = "agreed-text"
  boundary_arn  = "arn:aws:iam::111122223333:policy/limit"
}

run "role_is_created" {
  command = apply
}
