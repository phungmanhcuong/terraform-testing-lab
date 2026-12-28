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
  name       = "shop"
  account_id = "111122223333"
  tenants    = { acme = {}, zeta = {} }
}

run "each_customer_reaches_only_its_own_data" {
  command = plan

  assert {
    condition = alltrue([for t, p in output.policies : sort(flatten([for s in jsondecode(p).Statement : s.Resource])) == sort([
      "arn:aws:dynamodb:*:111122223333:table/shop-${t}",
      "arn:aws:s3:::shop-${t}/*",
    ])])
    error_message = "A customer can reach the data of another one."
  }
}
