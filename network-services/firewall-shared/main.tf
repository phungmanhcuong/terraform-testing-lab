# Network Firewall: an endpoint in a second network, and a rule group for another account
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

variable "delete_protection" {
  type    = bool
  default = true
}

resource "aws_networkfirewall_rule_group" "shared" {
  name     = "${var.name}-shared"
  capacity = 10
  type     = "STATEFUL"
  rules    = "drop tcp any any -> any 23 (sid:1; rev:1;)"
}

resource "aws_networkfirewall_resource_policy" "shared" {
  resource_arn = aws_networkfirewall_rule_group.shared.arn

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = ["network-firewall:ListRuleGroups", "network-firewall:CreateFirewallPolicy", "network-firewall:UpdateFirewallPolicy"]
      Resource  = aws_networkfirewall_rule_group.shared.arn
      Principal = { AWS = "arn:aws:iam::444455556666:root" }
    }]
  })
}

resource "aws_networkfirewall_firewall_policy" "main" {
  name = var.name

  firewall_policy {
    stateless_default_actions          = ["aws:forward_to_sfe"]
    stateless_fragment_default_actions = ["aws:forward_to_sfe"]

    stateful_rule_group_reference {
      resource_arn = aws_networkfirewall_rule_group.shared.arn
    }

    stateful_rule_group_reference {
      resource_arn = "arn:aws:network-firewall:us-east-1:aws-managed:stateful-rulegroup/ThreatSignaturesDoSActionOrder"
    }
  }
}

resource "aws_networkfirewall_firewall" "main" {
  name                     = var.name
  firewall_policy_arn      = aws_networkfirewall_firewall_policy.main.arn
  vpc_id                   = aws_vpc.main.id
  subnet_change_protection = var.delete_protection

  dynamic "subnet_mapping" {
    for_each = aws_subnet.this[*].id
    content {
      subnet_id = subnet_mapping.value
    }
  }
}

resource "aws_vpc" "second" {
  cidr_block = "10.1.0.0/16"
}

resource "aws_subnet" "second" {
  vpc_id            = aws_vpc.second.id
  cidr_block        = "10.1.0.0/28"
  availability_zone = data.aws_availability_zones.all.names[0]
}

resource "aws_networkfirewall_vpc_endpoint_association" "second" {
  firewall_arn = aws_networkfirewall_firewall.main.arn
  vpc_id       = aws_vpc.second.id

  subnet_mapping {
    subnet_id = aws_subnet.second.id
  }
}

resource "aws_s3_bucket" "logs" {
  bucket        = "${var.name}-firewall-logs"
  force_destroy = true
}

resource "aws_networkfirewall_logging_configuration" "main" {
  firewall_arn = aws_networkfirewall_firewall.main.arn

  logging_configuration {
    dynamic "log_destination_config" {
      for_each = ["ALERT", "FLOW"]
      content {
        log_destination      = { bucketName = aws_s3_bucket.logs.id, prefix = lower(log_destination_config.value) }
        log_destination_type = "S3"
        log_type             = log_destination_config.value
      }
    }
  }
}
