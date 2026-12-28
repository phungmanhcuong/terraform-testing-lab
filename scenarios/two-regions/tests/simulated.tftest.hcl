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

# The simulator checks the rules for copying files, but copies nothing. It never reports the copy of the table as ready, so the table is left out here.
override_resource {
  target = aws_dynamodb_table.this
}

variables {
  name          = "shop-files"
  copy_role_arn = "arn:aws:iam::111122223333:role/copy"
  regions       = { main = "eu-west-1", copy = "eu-central-1" }
}

run "both_sides_are_created" {
  command = apply
}
