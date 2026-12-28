mock_provider "aws" {}

variables {
  name   = "shop"
  region = "eu-west-1"
  cidr   = "10.0.0.0/16"
}

run "six_different_ranges_in_three_zones" {
  command = plan

  assert {
    condition     = length(distinct(concat([for s in aws_subnet.public : s.cidr_block], [for s in aws_subnet.private : s.cidr_block]))) == 6
    error_message = "Two subnets have the same range."
  }

  assert {
    condition     = length(distinct([for s in aws_subnet.private : s.availability_zone])) == 3
    error_message = "The private subnets must be in three zones."
  }
}

run "private_traffic_leaves_through_its_own_zone" {
  command = apply

  assert {
    condition     = alltrue([for k, r in aws_route.private : r.nat_gateway_id == aws_nat_gateway.this[k].id])
    error_message = "Each zone must use its own NAT gateway, or one broken zone stops all."
  }

  assert {
    condition     = alltrue([for k, n in aws_nat_gateway.this : n.subnet_id == aws_subnet.public[k].id])
    error_message = "A NAT gateway works only in a public subnet."
  }

  assert {
    condition     = alltrue([for r in aws_route.private : r.gateway_id == null || r.gateway_id == ""])
    error_message = "A private subnet must have no route to the internet gateway."
  }
}

run "only_the_application_reaches_the_database" {
  command = apply

  assert {
    condition     = aws_vpc_security_group_ingress_rule.database.referenced_security_group_id == aws_security_group.this["app"].id && aws_vpc_security_group_ingress_rule.database.cidr_ipv4 == null
    error_message = "Only the application may reach the database."
  }
}

run "smallest_range_is_accepted" {
  command = plan

  variables {
    cidr = "10.0.0.0/20"
  }
}

run "too_small_range_is_refused" {
  command = plan

  variables {
    cidr = "10.0.0.0/21"
  }

  expect_failures = [var.cidr]
}
