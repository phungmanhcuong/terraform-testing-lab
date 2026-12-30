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
    condition     = output.state == "available"
    error_message = "The seller has said yes."
  }
}

run "changed" {
  variables {
    events = ["Accept", "Reject"]
  }
}
