# The real AWS provider, with fake keys.
provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

variables {
  name            = "shop"
  certificate_arn = "arn:aws:acm:eu-west-1:111122223333:certificate/11111111-2222-3333-4444-555555555555"
  image           = "111122223333.dkr.ecr.eu-west-1.amazonaws.com/shop:1"
  roles           = { start = "arn:aws:iam::111122223333:role/start", app = "arn:aws:iam::111122223333:role/app" }
  network         = { vpc_id = "vpc-1", public_subnets = ["subnet-1", "subnet-2"], private_subnets = ["subnet-3", "subnet-4"] }
}

run "aws_provider_accepts_the_plan" {
  command = plan
}
