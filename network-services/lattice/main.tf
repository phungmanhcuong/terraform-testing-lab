# What the recorded module does not have: rules, targets, policies, logs, and resources in other networks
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

variable "step" {
  type    = number
  default = 10
}

data "aws_region" "here" {}

resource "aws_vpc" "main" {
  cidr_block = "10.60.0.0/16"
}

resource "aws_subnet" "main" {
  vpc_id     = aws_vpc.main.id
  cidr_block = "10.60.1.0/24"
}

resource "aws_security_group" "main" {
  name   = var.name
  vpc_id = aws_vpc.main.id
}

resource "aws_vpclattice_service_network" "main" {
  name      = var.name
  auth_type = "AWS_IAM"
  tags      = { step = tostring(var.step) }
}

resource "aws_vpclattice_service" "orders" {
  name                 = "${var.name}-orders"
  auth_type            = var.step == 10 ? "AWS_IAM" : "NONE"
  idle_timeout_seconds = 120
  tags                 = { step = tostring(var.step) }
}

# --- targets of three kinds

resource "aws_vpclattice_target_group" "addresses" {
  name = "${var.name}-addresses"
  type = "IP"

  config {
    port             = 443
    protocol         = "HTTPS"
    protocol_version = "HTTP1"
    vpc_identifier   = aws_vpc.main.id

    health_check {
      path                          = "/health"
      health_check_interval_seconds = 15
      healthy_threshold_count       = var.step == 10 ? 3 : 4

      matcher {
        value = "200-299"
      }
    }
  }
}

resource "aws_vpclattice_target_group_attachment" "address" {
  target_group_identifier = aws_vpclattice_target_group.addresses.id

  target {
    id   = "10.60.1.10"
    port = 8443
  }
}

resource "aws_iam_role" "code" {
  name = var.name
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "lambda.amazonaws.com" } }]
  })
}

data "archive_file" "code" {
  type        = "zip"
  output_path = "${path.module}/code.zip"
  source {
    filename = "main.py"
    content  = "def handler(event, context): return {'statusCode': 200}"
  }
}

resource "aws_lambda_function" "code" {
  function_name = var.name
  role          = aws_iam_role.code.arn
  runtime       = "python3.13"
  handler       = "main.handler"
  filename      = data.archive_file.code.output_path
}

resource "aws_vpclattice_target_group" "code" {
  name = "${var.name}-code"
  type = "LAMBDA"

  config {
    lambda_event_structure_version = "V2"
  }
}

resource "aws_vpclattice_target_group_attachment" "code" {
  target_group_identifier = aws_vpclattice_target_group.code.id

  target {
    id = aws_lambda_function.code.arn
  }
}

resource "aws_vpclattice_target_group" "raw" {
  name = "${var.name}-raw"
  type = "IP"

  config {
    port           = 5432
    protocol       = "TCP"
    vpc_identifier = aws_vpc.main.id
  }
}

# --- a listener with rules

resource "aws_vpclattice_listener" "web" {
  name               = "web"
  protocol           = "HTTP"
  port               = 8080
  service_identifier = aws_vpclattice_service.orders.id

  default_action {
    fixed_response {
      status_code = 404
    }
  }
  tags = { step = tostring(var.step) }
}

resource "aws_vpclattice_listener_rule" "api" {
  name                = "api"
  listener_identifier = aws_vpclattice_listener.web.listener_id
  service_identifier  = aws_vpclattice_service.orders.id
  priority            = 10

  match {
    http_match {
      method = "GET"

      path_match {
        case_sensitive = true
        match {
          prefix = "/api"
        }
      }

      header_matches {
        name = "x-kind"
        match {
          exact = "test"
        }
      }
    }
  }

  action {
    forward {
      target_groups {
        target_group_identifier = aws_vpclattice_target_group.addresses.id
        weight                  = var.step
      }
      target_groups {
        target_group_identifier = aws_vpclattice_target_group.code.id
        weight                  = 1
      }
    }
  }
}

resource "aws_vpclattice_listener_rule" "closed" {
  name                = "closed"
  listener_identifier = aws_vpclattice_listener.web.listener_id
  service_identifier  = aws_vpclattice_service.orders.id
  priority            = 90

  match {
    http_match {
      path_match {
        match {
          exact = "/closed"
        }
      }
    }
  }

  action {
    fixed_response {
      status_code = 500
    }
  }
}

# --- who may come in, and what is written down

resource "aws_vpclattice_service_network_vpc_association" "main" {
  vpc_identifier             = aws_vpc.main.id
  service_network_identifier = aws_vpclattice_service_network.main.id
  security_group_ids         = [aws_security_group.main.id]
  tags                       = { step = tostring(var.step) }
}

resource "aws_vpclattice_service_network_service_association" "orders" {
  service_identifier         = aws_vpclattice_service.orders.id
  service_network_identifier = aws_vpclattice_service_network.main.id
}

resource "aws_vpclattice_auth_policy" "orders" {
  resource_identifier = aws_vpclattice_service.orders.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = "*"
      Action    = "vpc-lattice-svcs:Invoke"
      Resource  = "*"
    }]
  })
}

resource "aws_vpclattice_resource_policy" "network" {
  resource_arn = aws_vpclattice_service_network.main.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = "arn:aws:iam::111122223333:root" }
      Action    = ["vpc-lattice:CreateServiceNetworkVpcAssociation", "vpc-lattice:GetServiceNetwork"]
      Resource  = aws_vpclattice_service_network.main.arn
    }]
  })
}

resource "aws_cloudwatch_log_group" "main" {
  name = "/lattice/${var.name}"
}

resource "aws_s3_bucket" "logs" {
  bucket        = "${var.name}-lattice-logs"
  force_destroy = true # AWS writes a folder into it at once
}

resource "aws_vpclattice_access_log_subscription" "service" {
  resource_identifier = aws_vpclattice_service.orders.id
  destination_arn     = aws_cloudwatch_log_group.main.arn
  tags                = { step = tostring(var.step) }
}

resource "aws_vpclattice_access_log_subscription" "network" {
  resource_identifier      = aws_vpclattice_service_network.main.arn
  destination_arn          = aws_s3_bucket.logs.arn
  service_network_log_type = "RESOURCE"
}

# --- resources behind a gateway

resource "aws_vpclattice_resource_gateway" "main" {
  name               = var.name
  vpc_id             = aws_vpc.main.id
  subnet_ids         = [aws_subnet.main.id]
  security_group_ids = [aws_security_group.main.id]
  tags               = { step = tostring(var.step) }
}

resource "aws_vpclattice_resource_configuration" "database" {
  name                        = "${var.name}-database"
  protocol                    = "TCP"
  resource_gateway_identifier = aws_vpclattice_resource_gateway.main.id
  port_ranges                 = var.step == 10 ? ["5432"] : ["5432", "6432"]

  resource_configuration_definition {
    dns_resource {
      domain_name     = "db.example.com"
      ip_address_type = "IPV4"
    }
  }
  tags = { step = tostring(var.step) }
}

resource "aws_vpclattice_resource_configuration" "all" {
  name                        = "${var.name}-all"
  type                        = "GROUP"
  protocol                    = "TCP"
  resource_gateway_identifier = aws_vpclattice_resource_gateway.main.id
}

resource "aws_vpclattice_resource_configuration" "one" {
  name                            = "${var.name}-one"
  type                            = "CHILD"
  port_ranges                     = ["80"]
  resource_configuration_group_id = aws_vpclattice_resource_configuration.all.id

  resource_configuration_definition {
    ip_resource {
      ip_address = "10.60.1.20"
    }
  }
}

resource "aws_vpclattice_service_network_resource_association" "database" {
  resource_configuration_identifier = aws_vpclattice_resource_configuration.database.id
  service_network_identifier        = aws_vpclattice_service_network.main.id
  tags                              = { step = tostring(var.step) }
}

resource "aws_vpclattice_domain_verification" "main" {
  domain_name = "shop.example.com"
  tags        = { step = tostring(var.step) }
}

# --- reading

data "aws_vpclattice_service" "orders" {
  name       = aws_vpclattice_service.orders.name
  depends_on = [aws_vpclattice_service.orders]
}

data "aws_vpclattice_service_network" "main" {
  service_network_identifier = aws_vpclattice_service_network.main.id
}

data "aws_vpclattice_listener" "web" {
  service_identifier  = aws_vpclattice_service.orders.id
  listener_identifier = aws_vpclattice_listener.web.listener_id
}

data "aws_vpclattice_auth_policy" "orders" {
  resource_identifier = aws_vpclattice_auth_policy.orders.resource_identifier
}

data "aws_vpclattice_resource_policy" "network" {
  resource_arn = aws_vpclattice_resource_policy.network.resource_arn
}

data "aws_vpclattice_service_network_service_associations" "main" {
  service_network_identifier = aws_vpclattice_service_network_service_association.orders.service_network_identifier
}

output "service_name" { value = data.aws_vpclattice_service.orders.dns_entry[0].domain_name }
output "associated" { value = length(data.aws_vpclattice_service_network_service_associations.main.items) }
output "proof" { value = aws_vpclattice_domain_verification.main.txt_record_name }
output "region" { value = data.aws_region.here.region }
