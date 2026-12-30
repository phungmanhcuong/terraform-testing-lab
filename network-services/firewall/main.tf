# A network whose traffic to the internet goes through AWS Network Firewall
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

variable "blocked" {
  description = "Web sites that nobody may open"
  type        = list(string)
}

variable "protected" {
  description = "Nobody may delete the firewall or change its network"
  type        = bool
  default     = false
}

data "aws_availability_zones" "all" {
  state = "available"
}

resource "aws_vpc" "main" {
  cidr_block = "10.40.0.0/16"
  tags       = { Name = var.name }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
}

resource "aws_subnet" "firewall" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.40.0.0/28"
  availability_zone = data.aws_availability_zones.all.names[0]
  tags              = { Name = "${var.name}-firewall" }
}

resource "aws_subnet" "app" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.40.1.0/24"
  availability_zone = data.aws_availability_zones.all.names[0]
  tags              = { Name = "${var.name}-app" }
}

resource "aws_networkfirewall_rule_group" "sites" {
  name        = "${var.name}-sites"
  description = "Web sites that nobody may open"
  capacity    = 100
  type        = "STATEFUL"

  rule_group {
    rules_source {
      rules_source_list {
        generated_rules_type = "DENYLIST"
        target_types         = ["HTTP_HOST", "TLS_SNI"]
        targets              = var.blocked
      }
    }
  }
}

resource "aws_networkfirewall_rule_group" "ports" {
  name     = "${var.name}-ports"
  capacity = 50
  type     = "STATEFUL"

  rule_group {
    rule_variables {
      ip_sets {
        key = "HOME"
        ip_set {
          definition = ["10.40.0.0/16"]
        }
      }
    }

    rules_source {
      stateful_rule {
        action = "DROP"
        header {
          source           = "$HOME"
          source_port      = "ANY"
          destination      = "ANY"
          destination_port = "23"
          direction        = "FORWARD"
          protocol         = "TCP"
        }
        rule_option {
          keyword  = "sid"
          settings = ["1"]
        }
      }
    }
  }
}

resource "aws_networkfirewall_rule_group" "suricata" {
  name     = "${var.name}-suricata"
  capacity = 10
  type     = "STATEFUL"
  rules    = "drop tcp any any -> any 445 (msg:\"no file shares\"; sid:2; rev:1;)"
}

resource "aws_networkfirewall_rule_group" "ping" {
  name     = "${var.name}-ping"
  capacity = 10
  type     = "STATELESS"

  rule_group {
    rules_source {
      stateless_rules_and_custom_actions {
        stateless_rule {
          priority = 1
          rule_definition {
            actions = ["aws:pass"]
            match_attributes {
              protocols = [1]
              source {
                address_definition = "10.40.0.0/16"
              }
              destination {
                address_definition = "0.0.0.0/0"
              }
            }
          }
        }
      }
    }
  }
}

resource "aws_networkfirewall_firewall_policy" "main" {
  name = var.name

  firewall_policy {
    stateless_default_actions          = ["aws:forward_to_sfe"]
    stateless_fragment_default_actions = ["aws:forward_to_sfe"]

    stateless_rule_group_reference {
      priority     = 1
      resource_arn = aws_networkfirewall_rule_group.ping.arn
    }

    dynamic "stateful_rule_group_reference" {
      for_each = [aws_networkfirewall_rule_group.sites.arn, aws_networkfirewall_rule_group.ports.arn, aws_networkfirewall_rule_group.suricata.arn]
      content {
        resource_arn = stateful_rule_group_reference.value
      }
    }
  }
}

resource "aws_networkfirewall_firewall" "main" {
  name                = var.name
  description         = "All traffic to the internet"
  firewall_policy_arn = aws_networkfirewall_firewall_policy.main.arn
  vpc_id              = aws_vpc.main.id
  delete_protection   = var.protected

  subnet_mapping {
    subnet_id = aws_subnet.firewall.id
  }
}

resource "aws_cloudwatch_log_group" "alerts" {
  name              = "/firewall/${var.name}"
  retention_in_days = 1
}

resource "aws_networkfirewall_logging_configuration" "main" {
  firewall_arn = aws_networkfirewall_firewall.main.arn

  logging_configuration {
    log_destination_config {
      log_destination      = { logGroup = aws_cloudwatch_log_group.alerts.name }
      log_destination_type = "CloudWatchLogs"
      log_type             = "ALERT"
    }
  }
}

locals {
  endpoint = one([for s in aws_networkfirewall_firewall.main.firewall_status[0].sync_states : s.attachment[0].endpoint_id])
}

resource "aws_route_table" "app" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block      = "0.0.0.0/0"
    vpc_endpoint_id = local.endpoint
  }
}

resource "aws_route_table_association" "app" {
  subnet_id      = aws_subnet.app.id
  route_table_id = aws_route_table.app.id
}

resource "aws_route_table" "firewall" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }
}

resource "aws_route_table_association" "firewall" {
  subnet_id      = aws_subnet.firewall.id
  route_table_id = aws_route_table.firewall.id
}

output "firewall" { value = aws_networkfirewall_firewall.main.arn }
output "policy" { value = aws_networkfirewall_firewall_policy.main.arn }
output "sites" { value = aws_networkfirewall_rule_group.sites.arn }
output "endpoint" { value = local.endpoint }
