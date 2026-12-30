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
    condition     = strcontains(aws_vpclattice_auth_policy.orders.policy, "vpc-lattice-svcs:Invoke")
    error_message = "the policy of a service can be read"
  }

  assert {
    condition     = strcontains(output.service_name, ".vpc-lattice-svcs.us-east-1.on.aws")
    error_message = "a service has a name of its region"
  }
}

run "changed" {
  variables {
    step = 20
  }

  assert {
    condition     = aws_vpclattice_listener_rule.api.action[0].forward[0].target_groups[0].weight == 20
    error_message = "the weight of a target group can change"
  }

  assert {
    condition     = output.associated == 1
    error_message = "one service is in the network"
  }
}
