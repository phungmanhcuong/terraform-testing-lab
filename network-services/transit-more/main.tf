# Transit gateways: two of them connected, Connect, multicast, lists of addresses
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
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
}

resource "aws_subnet" "this" {
  count             = 2
  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(aws_vpc.main.cidr_block, 8, count.index)
  availability_zone = data.aws_availability_zones.all.names[count.index]
}

variable "note" {
  type    = string
  default = "one"
}

resource "aws_ec2_transit_gateway" "this" {
  for_each                    = toset(["a", "b"])
  description                 = "${var.name} ${each.key} ${var.note}"
  multicast_support           = "enable"
  transit_gateway_cidr_blocks = each.key == "a" ? ["10.99.0.0/24"] : ["10.98.0.0/24"]
}

resource "aws_ec2_transit_gateway_vpc_attachment" "main" {
  transit_gateway_id     = aws_ec2_transit_gateway.this["a"].id
  vpc_id                 = aws_vpc.main.id
  subnet_ids             = [aws_subnet.this[0].id]
  appliance_mode_support = var.note == "one" ? "disable" : "enable"
}

resource "aws_ec2_transit_gateway_peering_attachment" "ab" {
  transit_gateway_id      = aws_ec2_transit_gateway.this["a"].id
  peer_transit_gateway_id = aws_ec2_transit_gateway.this["b"].id
  peer_region             = "us-east-1"
}

# In one region each side has an attachment of its own: only the one of the other side can be accepted.
# Without depends_on: with it, every change of a gateway would replace the accepter, and that deletes the peering.
data "aws_ec2_transit_gateway_peering_attachment" "ab" {
  filter {
    name   = "transit-gateway-id"
    values = [aws_ec2_transit_gateway_peering_attachment.ab.peer_transit_gateway_id]
  }
}

resource "aws_ec2_transit_gateway_peering_attachment_accepter" "ab" {
  transit_gateway_attachment_id = data.aws_ec2_transit_gateway_peering_attachment.ab.id
}

resource "aws_ec2_transit_gateway_connect" "sdwan" {
  transport_attachment_id = aws_ec2_transit_gateway_vpc_attachment.main.id
  transit_gateway_id      = aws_ec2_transit_gateway.this["a"].id
}

resource "aws_ec2_transit_gateway_connect_peer" "sdwan" {
  transit_gateway_attachment_id = aws_ec2_transit_gateway_connect.sdwan.id
  peer_address                  = "10.0.0.50"
  inside_cidr_blocks            = ["169.254.100.0/29"]
}

resource "aws_ec2_managed_prefix_list" "offices" {
  name           = var.name
  address_family = "IPv4"
  max_entries    = 5

  entry {
    cidr = var.note == "one" ? "192.0.2.0/24" : "198.51.100.0/24"
  }
}

resource "aws_ec2_transit_gateway_prefix_list_reference" "offices" {
  prefix_list_id                 = aws_ec2_managed_prefix_list.offices.id
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.main.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway.this["a"].association_default_route_table_id
}

resource "aws_ec2_transit_gateway_multicast_domain" "video" {
  transit_gateway_id     = aws_ec2_transit_gateway.this["a"].id
  static_sources_support = "enable"
}

resource "aws_ec2_transit_gateway_multicast_domain_association" "video" {
  subnet_id                           = aws_subnet.this[0].id
  transit_gateway_attachment_id       = aws_ec2_transit_gateway_vpc_attachment.main.id
  transit_gateway_multicast_domain_id = aws_ec2_transit_gateway_multicast_domain.video.id
}

resource "aws_network_interface" "camera" {
  subnet_id = aws_subnet.this[0].id
}

resource "aws_ec2_transit_gateway_multicast_group_source" "camera" {
  group_ip_address                    = "224.0.0.1"
  network_interface_id                = aws_network_interface.camera.id
  transit_gateway_multicast_domain_id = aws_ec2_transit_gateway_multicast_domain_association.video.transit_gateway_multicast_domain_id
}

resource "aws_ec2_transit_gateway_multicast_group_member" "camera" {
  group_ip_address                    = "224.0.0.2"
  network_interface_id                = aws_network_interface.camera.id
  transit_gateway_multicast_domain_id = aws_ec2_transit_gateway_multicast_domain_association.video.transit_gateway_multicast_domain_id
}

resource "aws_ec2_transit_gateway_policy_table" "main" {
  transit_gateway_id = aws_ec2_transit_gateway.this["b"].id
}

resource "aws_customer_gateway" "office" {
  bgp_asn    = 65020
  ip_address = "203.0.113.9"
  type       = "ipsec.1"
}

resource "aws_vpn_connection" "office" {
  customer_gateway_id = aws_customer_gateway.office.id
  transit_gateway_id  = aws_ec2_transit_gateway.this["a"].id
  type                = "ipsec.1"
}

data "aws_ec2_transit_gateway_route_table" "main" {
  id = aws_ec2_transit_gateway.this["a"].association_default_route_table_id
}
