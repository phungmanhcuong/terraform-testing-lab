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
  name           = "shop-data"
  account_id     = "111122223333"
  admin_role_arn = "arn:aws:iam::111122223333:role/key-admin"
  user_role_arns = ["arn:aws:iam::111122223333:role/shop"]
}

run "aws_provider_accepts_the_plan" {
  command = plan
}
