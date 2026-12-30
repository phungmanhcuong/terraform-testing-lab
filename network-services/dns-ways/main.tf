# DNS: every way to choose one of several records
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

variable "ttl" {
  type    = number
  default = 60
}

variable "offices" {
  type    = list(string)
  default = ["192.0.2.0/24"]
}

resource "aws_route53_zone" "main" {
  name = "${var.name}.example.net"
}

resource "aws_route53_health_check" "tcp" {
  fqdn              = "db.example.com"
  type              = "TCP"
  port              = 5432
  failure_threshold = 2
  request_interval  = 30
}

resource "aws_route53_record" "failover" {
  for_each        = { PRIMARY = "192.0.2.10", SECONDARY = "192.0.2.11" }
  zone_id         = aws_route53_zone.main.zone_id
  name            = "failover"
  type            = "A"
  ttl             = var.ttl
  records         = [each.value]
  set_identifier  = lower(each.key)
  health_check_id = aws_route53_health_check.tcp.id

  failover_routing_policy { type = each.key }
}

resource "aws_route53_record" "geo" {
  for_each       = { europe = ["EU", null], japan = [null, "JP"], rest = [null, "*"] }
  zone_id        = aws_route53_zone.main.zone_id
  name           = "geo"
  type           = "A"
  ttl            = var.ttl
  records        = ["192.0.2.20"]
  set_identifier = each.key

  geolocation_routing_policy {
    continent = each.value[0]
    country   = each.value[1]
  }
}

resource "aws_route53_record" "near" {
  for_each       = toset(["us-east-1", "eu-west-1"])
  zone_id        = aws_route53_zone.main.zone_id
  name           = "near"
  type           = "A"
  ttl            = var.ttl
  records        = ["192.0.2.30"]
  set_identifier = each.key

  geoproximity_routing_policy {
    aws_region = each.key
    bias       = 10
  }
}

resource "aws_route53_record" "fast" {
  for_each       = toset(["us-east-1", "eu-west-1"])
  zone_id        = aws_route53_zone.main.zone_id
  name           = "fast"
  type           = "A"
  ttl            = var.ttl
  records        = ["192.0.2.40"]
  set_identifier = each.key

  latency_routing_policy { region = each.key }
}

resource "aws_route53_record" "many" {
  for_each                         = { a = "192.0.2.50", b = "192.0.2.51" }
  zone_id                          = aws_route53_zone.main.zone_id
  name                             = "many"
  type                             = "A"
  ttl                              = var.ttl
  records                          = [each.value]
  set_identifier                   = each.key
  multivalue_answer_routing_policy = true
}

resource "aws_route53_cidr_collection" "offices" {
  name = var.name
}

resource "aws_route53_cidr_location" "office" {
  cidr_collection_id = aws_route53_cidr_collection.offices.id
  name               = "office"
  cidr_blocks        = var.offices
}

resource "aws_route53_record" "office" {
  for_each       = toset([aws_route53_cidr_location.office.name, "*"])
  zone_id        = aws_route53_zone.main.zone_id
  name           = "office"
  type           = "A"
  ttl            = var.ttl
  records        = ["192.0.2.60"]
  set_identifier = each.key == "*" ? "rest" : each.key

  cidr_routing_policy {
    collection_id = aws_route53_cidr_collection.offices.id
    location_name = each.key
  }
}
