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
  name   = "shop"
  region = "eu-west-1"
  cidr   = "10.0.0.0/16"
}

run "network_is_created" {
  command = apply

  assert {
    condition     = length(output.private_subnet_ids) == 3
    error_message = "Three private subnets are needed."
  }
}
