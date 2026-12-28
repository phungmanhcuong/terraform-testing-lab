# A simulated AWS on this computer (moto). run-top-services.sh sets its address in AWS_ENDPOINT_URL.
provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  s3_use_path_style           = true
  skip_credentials_validation = true
  skip_metadata_api_check     = true
}

variables {
  name            = "shop-site"
  domain          = "shop.example.com"
  api_domain      = "api.example.com"
  certificate_arn = "arn:aws:acm:us-east-1:111122223333:certificate/11111111-2222-3333-4444-555555555555"
  firewall_arn    = "arn:aws:wafv2:us-east-1:111122223333:global/webacl/shop/11111111-2222-3333-4444-555555555555"
}

run "created" {
  command = apply
}

run "visitors_come" {
  command   = apply
  state_key = "visitors_come"

  module {
    source = "./tests/probe"
  }

  variables {
    step = "visit"
    with = { id = run.created.id, bucket = var.name, domain = var.domain }
  }

  assert {
    condition     = output.found.start == "site index.html, stored"
    error_message = "The start page must come from the bucket."
  }

  assert {
    condition     = output.found.without_encryption == "redirect to https"
    error_message = "HTTP must lead to HTTPS."
  }

  assert {
    condition     = output.found.page_of_the_app == "site index.html, stored"
    error_message = "A page that is not a file must open the app."
  }

  assert {
    condition     = output.found.api == "api /api/orders, new each time, host api.example.com, https"
    error_message = "The API must get each request, with its own host name."
  }

  assert {
    condition     = output.found.api_order == "api /api/orders, new each time, host api.example.com, https"
    error_message = "Placing an order (POST) must reach the API."
  }

  assert {
    condition     = output.found.own_address == "yes"
    error_message = "The distribution must answer for shop.example.com."
  }

  assert {
    condition     = output.found.bucket_for_others == "closed"
    error_message = "Other distributions must not read the bucket."
  }
}
