mock_provider "aws" {
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-12345678", latest_version = 7 }
  }
}

variables {
  name    = "shop"
  image   = { id = "ami-12345678", root_device = "/dev/xvda" }
  release = "one"
  profile = "shop-server"
  network = {
    vpc_id            = "vpc-1"
    subnets           = ["subnet-1", "subnet-2"]
    balancer_group_id = "sg-1"
    target_group_arn  = "arn:aws:elasticloadbalancing:eu-west-1:111122223333:targetgroup/shop/1111111111111111"
  }
}

run "servers_are_locked_down" {
  command = apply

  assert {
    condition     = aws_launch_template.server.metadata_options[0].http_tokens == "required" && aws_launch_template.server.metadata_options[0].http_put_response_hop_limit == 1
    error_message = "The metadata of a server must need a token (IMDSv2)."
  }

  assert {
    condition     = tobool(aws_launch_template.server.block_device_mappings[0].ebs[0].encrypted)
    error_message = "The disk must be encrypted."
  }

  assert {
    condition     = tobool(aws_launch_template.server.block_device_mappings[0].ebs[0].delete_on_termination)
    error_message = "The disk must go away with its server, or it costs money forever."
  }
}

run "server_listens_where_the_firewall_is_open" {
  command = apply

  assert {
    condition     = strcontains(base64decode(aws_launch_template.server.user_data), "PORT=${aws_vpc_security_group_ingress_rule.server.from_port} ")
    error_message = "The server must listen on the port that the firewall opens."
  }
}

run "broken_servers_are_replaced" {
  command = apply

  assert {
    condition     = aws_autoscaling_group.server.health_check_type == "ELB" && aws_autoscaling_group.server.health_check_grace_period >= 60
    error_message = "A server that does not answer must be replaced, but not while it starts."
  }

  assert {
    condition     = toset(aws_autoscaling_group.server.vpc_zone_identifier) == toset(var.network.subnets)
    error_message = "Servers must be spread over all zones."
  }
}

run "a_release_reaches_every_server" {
  command = apply

  assert {
    condition     = aws_autoscaling_group.server.launch_template[0].version == "7"
    error_message = "The group must use the newest version of the template."
  }

  assert {
    condition     = try(aws_autoscaling_group.server.instance_refresh[0].preferences[0].min_healthy_percentage, 0) == 100
    error_message = "Running servers must be replaced one after the other."
  }
}

run "the_group_grows_in_time" {
  command = apply

  assert {
    condition     = aws_autoscaling_policy.processor.target_tracking_configuration[0].target_value <= 70
    error_message = "New servers need time to start, so the group must grow before 70%."
  }
}

run "one_server_is_refused" {
  command = plan

  variables {
    servers = { min = 1, max = 1 }
  }

  expect_failures = [var.servers]
}
