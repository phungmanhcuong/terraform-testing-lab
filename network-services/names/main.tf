# Names: an own zone for the network, a public one, a health check, and a list of names that nobody may ask for
terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "name" { type = string }

variable "weight" {
  type    = number
  default = 90
}

resource "aws_vpc" "main" {
  cidr_block           = "10.45.0.0/16"
  enable_dns_hostnames = true
}

resource "aws_route53_zone" "private" {
  name = "shop.internal"

  vpc {
    vpc_id = aws_vpc.main.id
  }
}

resource "aws_route53_zone" "public" {
  name          = "${var.name}.example.net"
  comment       = "Public names of the shop"
  force_destroy = true
}

resource "aws_route53_record" "db" {
  zone_id = aws_route53_zone.private.zone_id
  name    = "db"
  type    = "A"
  ttl     = 60
  records = ["10.45.0.10"]
}

resource "aws_route53_health_check" "web" {
  fqdn              = "www.example.com"
  type              = "HTTPS"
  port              = 443
  resource_path     = "/health"
  failure_threshold = 3
  request_interval  = 30
  tags              = { Name = var.name }
}

resource "aws_route53_record" "www" {
  for_each        = { old = var.weight, new = 100 - var.weight }
  zone_id         = aws_route53_zone.public.zone_id
  name            = "www"
  type            = "CNAME"
  ttl             = 60
  records         = ["${each.key}.example.com"]
  set_identifier  = each.key
  health_check_id = aws_route53_health_check.web.id

  weighted_routing_policy {
    weight = each.value
  }
}

resource "aws_route53_record" "text" {
  zone_id = aws_route53_zone.public.zone_id
  name    = ""
  type    = "TXT"
  ttl     = 300
  records = ["v=spf1 -all"]
}

resource "aws_route53_resolver_firewall_domain_list" "bad" {
  name    = "${var.name}-bad"
  domains = ["bad.example.com.", "*.worse.example.com."]
}

resource "aws_route53_resolver_firewall_rule_group" "main" {
  name = var.name
}

resource "aws_route53_resolver_firewall_rule" "block" {
  name                    = "block"
  action                  = "BLOCK"
  block_response          = "NXDOMAIN"
  priority                = 100
  firewall_domain_list_id = aws_route53_resolver_firewall_domain_list.bad.id
  firewall_rule_group_id  = aws_route53_resolver_firewall_rule_group.main.id
}

resource "aws_route53_resolver_firewall_rule_group_association" "main" {
  name                   = var.name
  firewall_rule_group_id = aws_route53_resolver_firewall_rule_group.main.id
  priority               = 200
  vpc_id                 = aws_vpc.main.id
}

resource "aws_cloudwatch_log_group" "questions" {
  name              = "/dns/${var.name}"
  retention_in_days = 1
}

resource "aws_route53_resolver_query_log_config" "main" {
  name            = var.name
  destination_arn = aws_cloudwatch_log_group.questions.arn
}

resource "aws_route53_resolver_query_log_config_association" "main" {
  resolver_query_log_config_id = aws_route53_resolver_query_log_config.main.id
  resource_id                  = aws_vpc.main.id
}

output "servers" { value = aws_route53_zone.public.name_servers }
