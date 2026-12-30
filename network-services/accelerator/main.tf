# Two fixed addresses for the whole world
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

resource "aws_vpc" "main" {
  cidr_block = "10.50.0.0/16"
}

resource "aws_eip" "web" {
  domain = "vpc"
}

resource "aws_globalaccelerator_accelerator" "main" {
  name            = var.name
  ip_address_type = "IPV4"
  enabled         = true
}

resource "aws_globalaccelerator_listener" "web" {
  accelerator_arn = aws_globalaccelerator_accelerator.main.arn
  protocol        = "TCP"

  port_range {
    from_port = 443
    to_port   = 443
  }
}

resource "aws_globalaccelerator_endpoint_group" "web" {
  listener_arn = aws_globalaccelerator_listener.web.arn

  endpoint_configuration {
    endpoint_id = aws_eip.web.allocation_id
    weight      = 100
  }
}

output "addresses" { value = aws_globalaccelerator_accelerator.main.ip_sets[0].ip_addresses }
