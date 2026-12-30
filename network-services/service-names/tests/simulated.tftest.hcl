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
    condition     = output.same && output.records == 8
    error_message = "NS, SOA, and for each server an A, an SRV, and the A of its own name"
  }
}

run "changed" {
  variables {
    ttl = 30
  }
}
