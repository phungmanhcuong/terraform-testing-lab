# What exists before the website: a web firewall and a certificate. CloudFront takes both from us-east-1 only, and refuses names that do not exist.
variable "name" { type = string }

resource "aws_wafv2_web_acl" "this" {
  region = "us-east-1"
  name   = var.name
  scope  = "CLOUDFRONT"

  default_action {
    allow {}
  }

  visibility_config {
    cloudwatch_metrics_enabled = false
    metric_name                = "website"
    sampled_requests_enabled   = false
  }
}

resource "tls_private_key" "this" {
  algorithm = "RSA"
}

resource "tls_self_signed_cert" "this" {
  private_key_pem       = tls_private_key.this.private_key_pem
  validity_period_hours = 24
  allowed_uses          = ["server_auth"]

  subject {
    common_name = "shop.example.com"
  }
}

resource "aws_acm_certificate" "this" {
  region           = "us-east-1"
  private_key      = tls_private_key.this.private_key_pem
  certificate_body = tls_self_signed_cert.this.cert_pem
}

output "firewall_arn" { value = aws_wafv2_web_acl.this.arn }
output "certificate_arn" { value = aws_acm_certificate.this.arn }
