# Two networks that see each other, once directly and once over a transit gateway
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

resource "aws_vpc" "this" {
  for_each   = { shop = "10.42.0.0/16", data = "10.43.0.0/16" }
  cidr_block = each.value
  tags       = { Name = "${var.name}-${each.key}" }

  enable_dns_hostnames = true # without it AWS refuses the DNS options of the peering
}

resource "aws_subnet" "this" {
  for_each          = aws_vpc.this
  vpc_id            = each.value.id
  cidr_block        = cidrsubnet(each.value.cidr_block, 8, 0)
  availability_zone = data.aws_availability_zones.all.names[0]
}

resource "aws_route_table" "this" {
  for_each = aws_vpc.this
  vpc_id   = each.value.id
}

resource "aws_vpc_peering_connection" "direct" {
  vpc_id      = aws_vpc.this["shop"].id
  peer_vpc_id = aws_vpc.this["data"].id
  auto_accept = true
}

resource "aws_vpc_peering_connection_options" "direct" {
  vpc_peering_connection_id = aws_vpc_peering_connection.direct.id

  requester {
    allow_remote_vpc_dns_resolution = true
  }

  accepter {
    allow_remote_vpc_dns_resolution = true
  }

  depends_on = [aws_vpc_dhcp_options_association.names]
}

resource "aws_vpc_dhcp_options" "names" {
  domain_name_servers = ["AmazonProvidedDNS"]
}

resource "aws_vpc_dhcp_options_association" "names" {
  for_each        = aws_vpc.this
  vpc_id          = each.value.id
  dhcp_options_id = aws_vpc_dhcp_options.names.id
}

resource "aws_route" "direct" {
  route_table_id            = aws_route_table.this["shop"].id
  destination_cidr_block    = aws_vpc.this["data"].cidr_block
  vpc_peering_connection_id = aws_vpc_peering_connection.direct.id
}

resource "aws_ec2_transit_gateway" "hub" {
  description                     = var.name
  default_route_table_association = "disable"
  default_route_table_propagation = "disable"
}

resource "aws_ec2_transit_gateway_vpc_attachment" "this" {
  for_each                                        = aws_vpc.this
  transit_gateway_id                              = aws_ec2_transit_gateway.hub.id
  vpc_id                                          = each.value.id
  subnet_ids                                      = [aws_subnet.this[each.key].id]
  transit_gateway_default_route_table_association = false
  transit_gateway_default_route_table_propagation = false
}

resource "aws_ec2_transit_gateway_route_table" "hub" {
  transit_gateway_id = aws_ec2_transit_gateway.hub.id
}

resource "aws_ec2_transit_gateway_route_table_association" "this" {
  for_each                       = aws_ec2_transit_gateway_vpc_attachment.this
  transit_gateway_attachment_id  = each.value.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.hub.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "this" {
  for_each                       = aws_ec2_transit_gateway_vpc_attachment.this
  transit_gateway_attachment_id  = each.value.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.hub.id
}

resource "aws_ec2_transit_gateway_route" "nowhere" {
  destination_cidr_block         = "192.0.2.0/24"
  blackhole                      = true
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.hub.id
}

resource "aws_route" "hub" {
  route_table_id         = aws_route_table.this["data"].id
  destination_cidr_block = "10.0.0.0/8"
  transit_gateway_id     = aws_ec2_transit_gateway.hub.id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment.this]
}

output "hub" { value = aws_ec2_transit_gateway.hub.id }
output "direct" { value = aws_vpc_peering_connection.direct.accept_status }
