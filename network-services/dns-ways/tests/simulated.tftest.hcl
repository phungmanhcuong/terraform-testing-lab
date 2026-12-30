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

run "created" {}

run "changed" {
  variables {
    ttl     = 120
    offices = ["192.0.2.0/25", "198.51.100.0/24"]
  }
}
