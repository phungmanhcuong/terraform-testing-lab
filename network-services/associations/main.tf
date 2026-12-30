# Everything that connects two parts of a network with each other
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

variable "port" {
  type    = number
  default = 443
}

resource "aws_internet_gateway" "main" {}

resource "aws_internet_gateway_attachment" "main" {
  internet_gateway_id = aws_internet_gateway.main.id
  vpc_id              = aws_vpc.main.id
}

resource "aws_vpn_gateway" "main" {}

resource "aws_vpn_gateway_attachment" "main" {
  vpc_id         = aws_vpc.main.id
  vpn_gateway_id = aws_vpn_gateway.main.id
}

resource "aws_route_table" "main" {
  vpc_id = aws_vpc.main.id
}

resource "aws_main_route_table_association" "main" {
  vpc_id         = aws_vpc.main.id
  route_table_id = aws_route_table.main.id
}

resource "aws_network_acl" "main" {
  vpc_id = aws_vpc.main.id
}

resource "aws_network_acl_association" "main" {
  network_acl_id = aws_network_acl.main.id
  subnet_id      = aws_subnet.this[0].id
}

resource "aws_network_acl_rule" "web" {
  network_acl_id = aws_network_acl.main.id
  rule_number    = 200
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = "0.0.0.0/0"
  from_port      = var.port
  to_port        = var.port
}

resource "aws_network_acl_rule" "ping" {
  network_acl_id  = aws_network_acl.main.id
  rule_number     = 201
  protocol        = "58"
  rule_action     = "allow"
  ipv6_cidr_block = "::/0"
  icmp_type       = -1
  icmp_code       = -1
}

resource "aws_security_group" "this" {
  count  = 2
  name   = "${var.name}-${count.index}"
  vpc_id = aws_vpc.main.id
}

resource "aws_security_group_rule" "web" {
  type              = "ingress"
  protocol          = "tcp"
  from_port         = var.port
  to_port           = var.port
  cidr_blocks       = ["10.0.0.0/16"]
  security_group_id = aws_security_group.this[0].id
}

resource "aws_vpc_security_group_ingress_rule" "from_other" {
  security_group_id            = aws_security_group.this[1].id
  referenced_security_group_id = aws_security_group.this[0].id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "aws_vpc_security_group_rules_exclusive" "other" {
  security_group_id = aws_security_group.this[1].id
  ingress_rule_ids  = [aws_vpc_security_group_ingress_rule.from_other.id]
  egress_rule_ids   = []
}

data "aws_ami" "linux" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2*-x86_64"]
  }
}

resource "aws_instance" "app" {
  ami           = data.aws_ami.linux.id
  instance_type = "t3.micro"
  subnet_id     = aws_subnet.this[0].id
}

resource "aws_network_interface" "second" {
  subnet_id = aws_subnet.this[0].id
}

resource "aws_network_interface_attachment" "second" {
  instance_id          = aws_instance.app.id
  network_interface_id = aws_network_interface.second.id
  device_index         = 1
}

resource "aws_network_interface_sg_attachment" "app" {
  security_group_id    = aws_security_group.this[0].id
  network_interface_id = aws_instance.app.primary_network_interface_id
}

resource "aws_eip" "this" {
  count  = 3
  domain = "vpc"
}

resource "aws_eip_association" "app" {
  instance_id   = aws_instance.app.id
  allocation_id = aws_eip.this[0].id
  depends_on    = [aws_internet_gateway_attachment.main]
}

resource "aws_nat_gateway" "main" {
  allocation_id = aws_eip.this[1].id
  subnet_id     = aws_subnet.this[1].id
  depends_on    = [aws_internet_gateway_attachment.main]

  lifecycle {
    ignore_changes = [secondary_allocation_ids]
  }
}

resource "aws_nat_gateway_eip_association" "second" {
  allocation_id  = aws_eip.this[2].id
  nat_gateway_id = aws_nat_gateway.main.id
}

resource "aws_ec2_managed_prefix_list" "offices" {
  name           = var.name
  address_family = "IPv4"
  max_entries    = 5
}

resource "aws_ec2_managed_prefix_list_entry" "office" {
  cidr           = "192.0.2.0/24"
  description    = "Office"
  prefix_list_id = aws_ec2_managed_prefix_list.offices.id
}

resource "aws_vpc" "second" {
  cidr_block = "10.1.0.0/16"
}

resource "aws_vpc_ipv6_cidr_block_association" "second" {
  vpc_id                           = aws_vpc.second.id
  assign_generated_ipv6_cidr_block = true
}

resource "aws_vpc_peering_connection" "this" {
  vpc_id      = aws_vpc.main.id
  peer_vpc_id = aws_vpc.second.id
}

resource "aws_vpc_peering_connection_accepter" "this" {
  vpc_peering_connection_id = aws_vpc_peering_connection.this.id
  auto_accept               = true
}
