# DNS: every kind of record, name servers that zones share, and every kind of health check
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

# --- zones

resource "aws_route53_delegation_set" "main" {
  reference_name = var.name
}

resource "aws_route53_zone" "main" {
  name              = "${var.name}.example.net"
  delegation_set_id = aws_route53_delegation_set.main.id
  tags              = { Name = var.name }
}

# --- records

locals {
  simple = {
    A     = ["192.0.2.1", "192.0.2.2"]
    AAAA  = ["2001:db8::1"]
    CAA   = ["0 issue \"amazon.com\""]
    CNAME = ["www.example.com"]
    MX    = ["10 mail.example.com", "20 mail2.example.com"]
    NS    = ["ns1.example.com", "ns2.example.com"]
    PTR   = ["www.example.com"]
    SRV   = ["1 10 5269 server.example.com"]
    TXT   = ["one", "two words"]
    DS    = ["12345 13 2 ${sha256("ds")}"]
    HTTPS = ["1 . alpn=\"h2\""]
  }
}

resource "aws_route53_record" "simple" {
  for_each = local.simple
  zone_id  = aws_route53_zone.main.zone_id
  name     = "simple-${lower(each.key)}"
  type     = each.key
  ttl      = var.ttl
  records  = each.value
}

resource "aws_route53_record" "wild" {
  zone_id = aws_route53_zone.main.zone_id
  name    = "*.Wild"
  type    = "A"
  ttl     = var.ttl
  records = ["192.0.2.9"]
}

resource "aws_route53_record" "alias" {
  zone_id = aws_route53_zone.main.zone_id
  name    = aws_route53_zone.main.name
  type    = "A"

  alias {
    name                   = aws_route53_record.simple["A"].fqdn
    zone_id                = aws_route53_zone.main.zone_id
    evaluate_target_health = true
  }
}

# --- health checks

resource "aws_route53_health_check" "http" {
  ip_address        = "8.8.8.8" # AWS forbids reserved addresses
  type              = "HTTP_STR_MATCH"
  port              = 80
  resource_path     = "/"
  search_string     = "fine"
  failure_threshold = var.ttl > 60 ? 5 : 3
  request_interval  = 10
  measure_latency   = true
  regions           = ["us-east-1", "us-west-1", "us-west-2"]
  tags              = { Name = "${var.name}-${var.ttl}" }
}

resource "aws_route53_health_check" "tcp" {
  fqdn              = "db.example.com"
  type              = "TCP"
  port              = 5432
  failure_threshold = 2
  request_interval  = 30
}

resource "aws_route53_health_check" "both" {
  type                   = "CALCULATED"
  child_health_threshold = 1
  child_healthchecks     = [aws_route53_health_check.http.id, aws_route53_health_check.tcp.id]
}

resource "aws_cloudwatch_metric_alarm" "errors" {
  alarm_name          = var.name
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "Errors"
  namespace           = "Shop"
  period              = 60
  statistic           = "Sum"
  threshold           = 5
}

resource "aws_route53_health_check" "alarm" {
  type                            = "CLOUDWATCH_METRIC"
  cloudwatch_alarm_name           = aws_cloudwatch_metric_alarm.errors.alarm_name
  cloudwatch_alarm_region         = "us-east-1"
  insufficient_data_health_status = "Healthy"
}

# --- looking for them

data "aws_route53_records" "all" {
  zone_id    = aws_route53_zone.main.zone_id
  depends_on = [aws_route53_record.simple, aws_route53_record.wild, aws_route53_record.alias]
}

data "aws_route53_delegation_set" "main" {
  id = aws_route53_delegation_set.main.id
}

output "names" { value = [for r in data.aws_route53_records.all.resource_record_sets : r.name] }
output "same_servers" { value = toset(data.aws_route53_delegation_set.main.name_servers) == toset(aws_route53_zone.main.name_servers) }
