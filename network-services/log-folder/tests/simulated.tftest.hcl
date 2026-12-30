provider "aws" {
  region                      = "us-east-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  s3_use_path_style           = true
  skip_credentials_validation = true
  skip_metadata_api_check     = true
}

variables {
  name = "shop"
}

run "created" {
  assert {
    condition     = length(output.files) > 0
    error_message = "AWS makes a folder in the bucket at once"
  }
}

run "changed" {
  variables {
    traffic = "REJECT"
  }
}
