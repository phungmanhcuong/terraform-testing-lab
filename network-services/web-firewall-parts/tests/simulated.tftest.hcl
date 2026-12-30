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
    condition     = output.found
    error_message = "a web ACL is found by its name"
  }

  assert {
    condition     = output.common == 700
    error_message = "the common rule group of AWS needs 700 units"
  }

  assert {
    # robots 50 + 2, slow-down 2 + 2 keys of 30, bad 1 + 4
    condition     = output.capacity == 119
    error_message = "the capacity is the sum of the statements"
  }
}

run "changed" {
  variables {
    step = 2
  }

  assert {
    condition     = length(aws_wafv2_ip_set.bad.addresses) == 2
    error_message = "a set of addresses can grow"
  }
}
