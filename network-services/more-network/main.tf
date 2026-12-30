# More of the network: names for services, a way in for laptops, questions to our own name servers, a copy of traffic, a test of the way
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
  cidr_block           = "10.51.0.0/16"
  enable_dns_hostnames = true
}

resource "aws_subnet" "this" {
  count             = 2
  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(aws_vpc.main.cidr_block, 8, count.index)
  availability_zone = data.aws_availability_zones.all.names[count.index]
}

resource "aws_security_group" "main" {
  name   = var.name
  vpc_id = aws_vpc.main.id
}

resource "aws_service_discovery_private_dns_namespace" "main" {
  name = "${var.name}.internal"
  vpc  = aws_vpc.main.id
}

resource "aws_service_discovery_service" "orders" {
  name = "orders"

  dns_config {
    namespace_id = aws_service_discovery_private_dns_namespace.main.id
    dns_records {
      ttl  = 10
      type = "A"
    }
  }
}

resource "aws_service_discovery_instance" "orders" {
  instance_id = "one"
  service_id  = aws_service_discovery_service.orders.id
  attributes  = { AWS_INSTANCE_IPV4 = "10.51.0.20" }
}

resource "aws_route53_resolver_endpoint" "out" {
  name               = var.name
  direction          = "OUTBOUND"
  security_group_ids = [aws_security_group.main.id]

  dynamic "ip_address" {
    for_each = aws_subnet.this[*].id
    content {
      subnet_id = ip_address.value
    }
  }
}

resource "aws_route53_resolver_rule" "office" {
  name                 = var.name
  domain_name          = "office.example.com"
  rule_type            = "FORWARD"
  resolver_endpoint_id = aws_route53_resolver_endpoint.out.id

  target_ip {
    ip = "192.0.2.53"
  }
}

resource "aws_route53_resolver_rule_association" "office" {
  resolver_rule_id = aws_route53_resolver_rule.office.id
  vpc_id           = aws_vpc.main.id
}

resource "tls_private_key" "vpn" {
  algorithm = "RSA"
}

resource "tls_self_signed_cert" "vpn" {
  private_key_pem       = tls_private_key.vpn.private_key_pem
  validity_period_hours = 24
  is_ca_certificate     = true
  allowed_uses          = ["cert_signing", "digital_signature", "key_encipherment", "server_auth", "client_auth"]

  subject {
    common_name = "vpn.example.com"
  }
}

resource "aws_acm_certificate" "vpn" {
  private_key      = tls_private_key.vpn.private_key_pem
  certificate_body = tls_self_signed_cert.vpn.cert_pem
}

resource "aws_ec2_client_vpn_endpoint" "laptops" {
  description            = var.name
  server_certificate_arn = aws_acm_certificate.vpn.arn
  client_cidr_block      = "10.200.0.0/22"
  split_tunnel           = true

  authentication_options {
    type                       = "certificate-authentication"
    root_certificate_chain_arn = aws_acm_certificate.vpn.arn
  }

  connection_log_options {
    enabled = false
  }
}

resource "aws_ec2_client_vpn_authorization_rule" "all" {
  client_vpn_endpoint_id = aws_ec2_client_vpn_endpoint.laptops.id
  target_network_cidr    = aws_vpc.main.cidr_block
  authorize_all_groups   = true
}

resource "aws_network_interface" "this" {
  count           = 2
  subnet_id       = aws_subnet.this[0].id
  security_groups = [aws_security_group.main.id]
}

resource "aws_ec2_traffic_mirror_filter" "web" {
  description = var.name
}

resource "aws_ec2_traffic_mirror_filter_rule" "web" {
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.web.id
  destination_cidr_block   = "10.51.0.0/16"
  source_cidr_block        = "0.0.0.0/0"
  rule_action              = "accept"
  rule_number              = 1
  traffic_direction        = "ingress"
  protocol                 = 6

  destination_port_range {
    from_port = 443
    to_port   = 443
  }
}

resource "aws_ec2_network_insights_path" "way" {
  source           = aws_network_interface.this[0].id
  destination      = aws_network_interface.this[1].id
  protocol         = "tcp"
  destination_port = 443
}

output "namespace" { value = aws_service_discovery_private_dns_namespace.main.id }
