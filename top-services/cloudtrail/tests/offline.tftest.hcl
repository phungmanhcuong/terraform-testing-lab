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
  name               = "shop-trail"
  account_id         = "111122223333"
  region             = "eu-west-1"
  key_arn            = "arn:aws:kms:eu-west-1:111122223333:key/11111111-2222-3333-4444-555555555555"
  role_arn           = "arn:aws:iam::111122223333:role/trail"
  alert_topic_arn    = "arn:aws:sns:eu-west-1:111122223333:alerts"
  watched_bucket_arn = "arn:aws:s3:::shop-data"
}

run "aws_provider_accepts_the_plan" {
  command = plan
}
