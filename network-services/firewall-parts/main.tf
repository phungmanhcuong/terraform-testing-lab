# The parts of Network Firewall that cost nothing: strict order, exceptions, a shared rule group, TLS inspection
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

variable "order" {
  type    = string
  default = "STRICT_ORDER"
}

data "aws_caller_identity" "me" {}

resource "aws_networkfirewall_rule_group" "first" {
  name     = "${var.name}-first"
  capacity = 20
  type     = "STATEFUL"
  tags     = { team = "net" }

  rule_group {
    stateful_rule_options {
      rule_order = var.order
    }

    rule_variables {
      port_sets {
        key = "WEB"
        port_set {
          definition = ["80", "443"]
        }
      }
    }

    rules_source {
      rules_string = "pass tcp any any -> any $WEB (msg:\"web\"; sid:10; rev:1;)"
    }
  }
}

resource "aws_networkfirewall_rule_group" "count" {
  name     = "${var.name}-count"
  capacity = 30
  type     = "STATELESS"

  rule_group {
    rules_source {
      stateless_rules_and_custom_actions {
        custom_action {
          action_name = "Count"
          action_definition {
            publish_metric_action {
              dimension {
                value = "shop"
              }
            }
          }
        }
        stateless_rule {
          priority = 5
          rule_definition {
            actions = ["aws:drop", "Count"]
            match_attributes {
              protocols = [6]
              source {
                address_definition = "192.0.2.0/24"
              }
              source_port {
                from_port = 1024
                to_port   = 65535
              }
              destination {
                address_definition = "10.0.0.0/8"
              }
              destination_port {
                from_port = 22
                to_port   = 22
              }
              tcp_flag {
                flags = ["SYN"]
                masks = ["SYN", "ACK"]
              }
            }
          }
        }
      }
    }
  }
}

resource "aws_networkfirewall_firewall_policy" "strict" {
  name        = var.name
  description = "Checked in the order that we give"
  tags        = { team = "net" }

  firewall_policy {
    stateless_default_actions          = ["aws:forward_to_sfe"]
    stateless_fragment_default_actions = ["aws:drop"]
    stateful_default_actions           = ["aws:drop_established", "aws:alert_established"]

    stateful_engine_options {
      rule_order              = "STRICT_ORDER"
      stream_exception_policy = "REJECT"
    }

    stateful_rule_group_reference {
      priority     = 10
      resource_arn = aws_networkfirewall_rule_group.first.arn
    }

    stateless_rule_group_reference {
      priority     = 20
      resource_arn = aws_networkfirewall_rule_group.count.arn
    }
  }
}

resource "tls_private_key" "ca" {
  algorithm = "RSA"
}

resource "tls_self_signed_cert" "ca" {
  private_key_pem       = tls_private_key.ca.private_key_pem
  is_ca_certificate     = true
  validity_period_hours = 24
  allowed_uses          = ["cert_signing", "crl_signing", "digital_signature"]

  subject {
    common_name = "shop.example.com"
  }
}

resource "aws_acm_certificate" "ca" {
  private_key      = tls_private_key.ca.private_key_pem
  certificate_body = tls_self_signed_cert.ca.cert_pem
}

resource "aws_networkfirewall_tls_inspection_configuration" "main" {
  name = var.name

  tls_inspection_configuration {
    server_certificate_configuration {
      certificate_authority_arn = aws_acm_certificate.ca.arn

      check_certificate_revocation_status {
        revoked_status_action = "REJECT"
        unknown_status_action = "PASS"
      }

      scope {
        protocols = [6]
        source {
          address_definition = "10.0.0.0/8"
        }
        source_ports {
          from_port = 0
          to_port   = 65535
        }
        destination {
          address_definition = "0.0.0.0/0"
        }
        destination_ports {
          from_port = 443
          to_port   = 443
        }
      }
    }
  }
}

output "policy" { value = aws_networkfirewall_firewall_policy.strict.arn }
output "tls" { value = aws_networkfirewall_tls_inspection_configuration.main.arn }
