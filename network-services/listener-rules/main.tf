# Load balancers: rules, more certificates, certificates of clients, and one for firewalls
terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }
}

variable "name" { type = string }

data "aws_availability_zones" "all" {
  state = "available"
}

resource "aws_vpc" "main" {
  cidr_block                       = "10.0.0.0/16"
  enable_dns_hostnames             = true
  assign_generated_ipv6_cidr_block = true
}

resource "aws_subnet" "this" {
  count             = 2
  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(aws_vpc.main.cidr_block, 8, count.index)
  availability_zone = data.aws_availability_zones.all.names[count.index]
}

variable "path" {
  type    = string
  default = "/api/*"
}

resource "tls_private_key" "this" {
  algorithm = "RSA"
}

resource "tls_self_signed_cert" "this" {
  for_each              = toset(["www.example.com", "api.example.com"])
  private_key_pem       = tls_private_key.this.private_key_pem
  validity_period_hours = 24
  is_ca_certificate     = true
  allowed_uses          = ["server_auth", "cert_signing"]

  subject {
    common_name = each.key
  }
}

resource "aws_acm_certificate" "this" {
  for_each         = tls_self_signed_cert.this
  private_key      = tls_private_key.this.private_key_pem
  certificate_body = each.value.cert_pem
}

resource "aws_s3_bucket" "certificates" {
  bucket        = "${var.name}-certificates"
  force_destroy = true
}

resource "aws_s3_object" "ca" {
  bucket  = aws_s3_bucket.certificates.id
  key     = "ca.pem"
  content = tls_self_signed_cert.this["www.example.com"].cert_pem
}

resource "aws_lb_trust_store" "clients" {
  name                             = var.name
  ca_certificates_bundle_s3_bucket = aws_s3_object.ca.bucket
  ca_certificates_bundle_s3_key    = aws_s3_object.ca.key
}

resource "aws_lb" "web" {
  name     = var.name
  internal = true
  subnets  = aws_subnet.this[*].id
}

resource "aws_lb_target_group" "web" {
  count    = 2
  name     = "${var.name}-${count.index}"
  port     = 80
  protocol = "HTTP"
  vpc_id   = aws_vpc.main.id
}

resource "aws_lb_listener" "web" {
  load_balancer_arn = aws_lb.web.arn
  port              = 443
  protocol          = "HTTPS"
  certificate_arn   = aws_acm_certificate.this["www.example.com"].arn

  mutual_authentication {
    mode            = "verify"
    trust_store_arn = aws_lb_trust_store.clients.arn
  }

  default_action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      message_body = "not here"
      status_code  = "404"
    }
  }
}

resource "aws_lb_listener_certificate" "api" {
  listener_arn    = aws_lb_listener.web.arn
  certificate_arn = aws_acm_certificate.this["api.example.com"].arn
}

resource "aws_lb_listener_rule" "api" {
  listener_arn = aws_lb_listener.web.arn
  priority     = 10

  action {
    type = "forward"

    forward {
      target_group {
        arn    = aws_lb_target_group.web[0].arn
        weight = 90
      }
      target_group {
        arn    = aws_lb_target_group.web[1].arn
        weight = 10
      }
    }
  }

  condition {
    path_pattern {
      values = [var.path]
    }
  }
}

resource "aws_lb" "firewall" {
  name               = "${var.name}-gwy"
  load_balancer_type = "gateway"
  subnets            = [aws_subnet.this[0].id]
}

resource "aws_lb_target_group" "firewall" {
  name     = "${var.name}-gwy"
  port     = 6081
  protocol = "GENEVE"
  vpc_id   = aws_vpc.main.id

  health_check {
    port     = 80
    protocol = "HTTP"
  }
}

resource "aws_lb_listener" "firewall" {
  load_balancer_arn = aws_lb.firewall.arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.firewall.arn
  }
}

resource "aws_vpc_endpoint_service" "firewall" {
  acceptance_required        = false
  gateway_load_balancer_arns = [aws_lb.firewall.arn]
}

resource "aws_vpc_endpoint" "firewall" {
  service_name      = aws_vpc_endpoint_service.firewall.service_name
  subnet_ids        = [aws_subnet.this[0].id] # the zone of the load balancer
  vpc_endpoint_type = "GatewayLoadBalancer"
  vpc_id            = aws_vpc.main.id
}
