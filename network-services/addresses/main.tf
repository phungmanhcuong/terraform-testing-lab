# One plan for all addresses: IPAM hands out networks that never overlap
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

data "aws_region" "here" {}

resource "aws_vpc_ipam" "main" {
  description = var.name
  tier        = "advanced" # the free one makes no private pools

  operating_regions {
    region_name = data.aws_region.here.region
  }
}

resource "aws_vpc_ipam_pool" "all" {
  address_family = "ipv4"
  ipam_scope_id  = aws_vpc_ipam.main.private_default_scope_id
  locale         = data.aws_region.here.region
}

resource "aws_vpc_ipam_pool_cidr" "all" {
  ipam_pool_id = aws_vpc_ipam_pool.all.id
  cidr         = "10.64.0.0/12"
}

resource "aws_vpc" "main" {
  ipv4_ipam_pool_id   = aws_vpc_ipam_pool.all.id
  ipv4_netmask_length = 24
  depends_on          = [aws_vpc_ipam_pool_cidr.all]
}

output "network" { value = aws_vpc.main.cidr_block }
