# Services that find each other with VPC Lattice, and a way in from all over the world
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
  cidr_block = "10.49.0.0/16"
}

resource "aws_vpclattice_service_network" "main" {
  name      = var.name
  auth_type = "NONE"
}

resource "aws_vpclattice_service" "orders" {
  name      = "${var.name}-orders"
  auth_type = "NONE"
}

resource "aws_vpclattice_target_group" "orders" {
  name = "${var.name}-orders"
  type = "IP"

  config {
    port           = 80
    protocol       = "HTTP"
    vpc_identifier = aws_vpc.main.id
  }
}

resource "aws_vpclattice_listener" "orders" {
  name               = "web"
  protocol           = "HTTP"
  service_identifier = aws_vpclattice_service.orders.id

  default_action {
    forward {
      target_groups {
        target_group_identifier = aws_vpclattice_target_group.orders.id
      }
    }
  }
}

resource "aws_vpclattice_service_network_service_association" "orders" {
  service_identifier         = aws_vpclattice_service.orders.id
  service_network_identifier = aws_vpclattice_service_network.main.id
}

resource "aws_vpclattice_service_network_vpc_association" "main" {
  vpc_identifier             = aws_vpc.main.id
  service_network_identifier = aws_vpclattice_service_network.main.id
}

output "name" { value = aws_vpclattice_service.orders.dns_entry[0].domain_name }
