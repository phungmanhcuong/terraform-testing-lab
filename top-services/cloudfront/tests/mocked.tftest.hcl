mock_provider "aws" {}

variables {
  name            = "shop-site"
  domain          = "shop.example.com"
  api_domain      = "api.example.com"
  certificate_arn = "arn:aws:acm:us-east-1:111122223333:certificate/11111111-2222-3333-4444-555555555555"
  firewall_arn    = "arn:aws:wafv2:us-east-1:111122223333:global/webacl/shop/11111111-2222-3333-4444-555555555555"
}

run "visitors_are_protected" {
  command = apply

  assert {
    condition     = alltrue([for b in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) : contains(["redirect-to-https", "https-only"], b.viewer_protocol_policy)])
    error_message = "Nothing may be sent without encryption."
  }

  assert {
    condition     = one(aws_cloudfront_distribution.this.viewer_certificate).minimum_protocol_version == "TLSv1.2_2021"
    error_message = "Old encryption (TLS 1.0 and 1.1) must be refused."
  }

  assert {
    condition     = alltrue([for b in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) : b.response_headers_policy_id == "67f7725c-6f97-4210-82d7-5512b31e9d03"])
    error_message = "Every answer needs the security headers."
  }

  assert {
    condition     = aws_cloudfront_distribution.this.web_acl_id == var.firewall_arn
    error_message = "The web firewall must be in front."
  }
}

run "answers_of_the_api_are_never_stored" {
  command = apply

  assert {
    condition     = one(aws_cloudfront_distribution.this.ordered_cache_behavior).cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
    error_message = "One customer would see the orders of another one."
  }

  assert {
    condition     = one([for o in aws_cloudfront_distribution.this.origin : one(o.custom_origin_config).origin_protocol_policy if o.origin_id == "api"]) == "https-only"
    error_message = "The way to the API must be encrypted too."
  }
}

run "only_our_distribution_reads_the_bucket" {
  command = apply

  assert {
    condition     = try(jsondecode(aws_s3_bucket_policy.site.policy).Statement[0].Condition.StringEquals["AWS:SourceArn"], "") == aws_cloudfront_distribution.this.arn
    error_message = "Any CloudFront customer could read the bucket."
  }
}

run "certificate_from_another_region_is_refused" {
  command = plan

  variables {
    certificate_arn = "arn:aws:acm:eu-west-1:111122223333:certificate/11111111-2222-3333-4444-555555555555"
  }

  expect_failures = [var.certificate_arn]
}
