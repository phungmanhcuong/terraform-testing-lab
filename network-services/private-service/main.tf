# A service for other networks, without the internet: a network load balancer behind PrivateLink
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

data "aws_caller_identity" "me" {}

resource "aws_vpc" "this" {
  for_each   = { seller = "10.47.0.0/16", buyer = "10.48.0.0/16" }
  cidr_block = each.value
  tags       = { Name = "${var.name}-${each.key}" }
}

resource "aws_subnet" "this" {
  for_each          = aws_vpc.this
  vpc_id            = each.value.id
  cidr_block        = cidrsubnet(each.value.cidr_block, 8, 0)
  availability_zone = data.aws_availability_zones.all.names[0]
}

resource "aws_lb" "seller" {
  name               = var.name
  internal           = true
  load_balancer_type = "network"
  subnets            = [aws_subnet.this["seller"].id]
}

resource "aws_lb_target_group" "seller" {
  name        = var.name
  port        = 5432
  protocol    = "TCP"
  target_type = "ip"
  vpc_id      = aws_vpc.this["seller"].id
}

resource "aws_lb_target_group_attachment" "seller" {
  target_group_arn = aws_lb_target_group.seller.arn
  target_id        = "10.47.0.20"
}

resource "aws_lb_listener" "seller" {
  load_balancer_arn = aws_lb.seller.arn
  port              = 5432
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.seller.arn
  }
}

resource "aws_vpc_endpoint_service" "seller" {
  acceptance_required        = false
  network_load_balancer_arns = [aws_lb.seller.arn]
  allowed_principals         = ["arn:aws:iam::${data.aws_caller_identity.me.account_id}:root"]
}

resource "aws_security_group" "buyer" {
  name   = "${var.name}-buyer"
  vpc_id = aws_vpc.this["buyer"].id
}

resource "aws_vpc_endpoint" "buyer" {
  vpc_id             = aws_vpc.this["buyer"].id
  service_name       = aws_vpc_endpoint_service.seller.service_name
  vpc_endpoint_type  = "Interface"
  subnet_ids         = [aws_subnet.this["buyer"].id]
  security_group_ids = [aws_security_group.buyer.id]
}

output "state" { value = aws_vpc_endpoint.buyer.state }
