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
    condition     = contains(output.names, "\\052.wild.${var.name}.example.net.")
    error_message = "the record for all names is not there"
  }

  assert {
    condition     = output.same_servers
    error_message = "the zone has other name servers than its set"
  }
}

run "changed" {
  variables {
    ttl = 120
  }
}
