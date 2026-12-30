# Names for services: a private and a public namespace, one that is only for programs, and services with their servers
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
  default = 10
}

resource "aws_vpc" "main" {
  cidr_block           = "10.80.0.0/16"
  enable_dns_hostnames = true
}

resource "aws_service_discovery_private_dns_namespace" "inside" {
  name        = "${var.name}.internal"
  description = "Inside, ${var.ttl} seconds"
  vpc         = aws_vpc.main.id
  tags        = { ttl = var.ttl }
}

resource "aws_service_discovery_public_dns_namespace" "outside" {
  name        = "${var.name}.example.net"
  description = "Outside, ${var.ttl} seconds"
}

resource "aws_service_discovery_http_namespace" "programs" {
  name        = var.name
  description = "For programs, ${var.ttl} seconds"
}

resource "aws_service_discovery_service" "orders" {
  name        = "orders"
  description = "Orders, ${var.ttl} seconds"

  dns_config {
    namespace_id   = aws_service_discovery_private_dns_namespace.inside.id
    routing_policy = "MULTIVALUE"
    dns_records {
      ttl  = var.ttl
      type = "A"
    }
    dns_records {
      ttl  = var.ttl
      type = "SRV"
    }
  }

  tags = { ttl = var.ttl }
}

resource "aws_service_discovery_service" "web" {
  name = "web"

  dns_config {
    namespace_id   = aws_service_discovery_public_dns_namespace.outside.id
    routing_policy = "WEIGHTED"
    dns_records {
      ttl  = var.ttl
      type = "A"
    }
  }

  health_check_config {
    type              = "HTTP"
    resource_path     = var.ttl > 10 ? "/health" : "/"
    failure_threshold = 2
  }
}

resource "aws_service_discovery_service" "jobs" {
  name         = "jobs"
  namespace_id = aws_service_discovery_http_namespace.programs.id
  type         = "HTTP"

  health_check_custom_config {
    failure_threshold = 1 # the provider does not send an empty block
  }
}

resource "aws_service_discovery_instance" "orders" {
  for_each    = { one = "10.80.0.20", two = "10.80.0.${20 + var.ttl}" }
  instance_id = each.key
  service_id  = aws_service_discovery_service.orders.id
  attributes  = { AWS_INSTANCE_IPV4 = each.value, AWS_INSTANCE_PORT = "8080", colour = "blue" }
}

resource "aws_service_discovery_instance" "jobs" {
  instance_id = "one"
  service_id  = aws_service_discovery_service.jobs.id
  attributes  = { place = "cellar" }
}

data "aws_service_discovery_dns_namespace" "inside" {
  name = aws_service_discovery_private_dns_namespace.inside.name
  type = "DNS_PRIVATE"
}

data "aws_service_discovery_http_namespace" "programs" {
  name = aws_service_discovery_http_namespace.programs.name
}

data "aws_service_discovery_service" "orders" {
  name         = aws_service_discovery_service.orders.name
  namespace_id = aws_service_discovery_private_dns_namespace.inside.id
}

data "aws_route53_records" "inside" {
  zone_id    = aws_service_discovery_private_dns_namespace.inside.hosted_zone
  depends_on = [aws_service_discovery_instance.orders]
}

output "records" { value = length(data.aws_route53_records.inside.resource_record_sets) }
output "same" { value = data.aws_service_discovery_dns_namespace.inside.id == aws_service_discovery_private_dns_namespace.inside.id }
