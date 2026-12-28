mock_provider "aws" {
  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws:elasticloadbalancing:eu-west-1:111122223333:loadbalancer/app/invented/1" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:eu-west-1:111122223333:targetgroup/invented/1" }
  }
  mock_resource "aws_ecs_task_definition" {
    defaults = { arn = "arn:aws:ecs:eu-west-1:111122223333:task-definition/invented:1" }
  }
}

variables {
  name            = "shop"
  certificate_arn = "arn:aws:acm:eu-west-1:111122223333:certificate/11111111-2222-3333-4444-555555555555"
  image           = "111122223333.dkr.ecr.eu-west-1.amazonaws.com/shop:1"
  roles           = { start = "arn:aws:iam::111122223333:role/start", app = "arn:aws:iam::111122223333:role/app" }
  network         = { vpc_id = "vpc-1", public_subnets = ["subnet-1", "subnet-2"], private_subnets = ["subnet-3", "subnet-4"] }
}

run "one_port_all_the_way" {
  command = apply

  assert {
    condition = length(distinct([
      tostring(aws_lb_target_group.app.port),
      tostring(one(aws_ecs_service.app.load_balancer).container_port),
      tostring(jsondecode(aws_ecs_task_definition.app.container_definitions)[0].portMappings[0].containerPort),
      tostring(aws_vpc_security_group_ingress_rule.app.from_port),
      tostring(aws_vpc_security_group_egress_rule.balancer_to_app.to_port),
      { for e in jsondecode(aws_ecs_task_definition.app.container_definitions)[0].environment : e.name => e.value }.PORT,
    ])) == 1
    error_message = "Load balancer, firewall and container must use the same port."
  }

  assert {
    condition     = aws_lb_target_group.app.health_check[0].path == "/health"
    error_message = "The app answers health checks at /health."
  }
}

run "only_encrypted_and_only_through_the_balancer" {
  command = apply

  assert {
    condition     = aws_lb_listener.http.default_action[0].type == "redirect"
    error_message = "HTTP must lead to HTTPS."
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.app.cidr_ipv4 == null && aws_vpc_security_group_ingress_rule.app.referenced_security_group_id == aws_security_group.balancer.id
    error_message = "Only the load balancer may reach the containers."
  }

  assert {
    condition     = toset(aws_ecs_service.app.network_configuration[0].subnets) == toset(var.network.private_subnets) && !aws_ecs_service.app.network_configuration[0].assign_public_ip
    error_message = "Containers belong into the private subnets."
  }
}

run "a_release_has_no_gap" {
  command = apply

  assert {
    condition     = aws_ecs_service.app.deployment_minimum_healthy_percent >= 100 && aws_ecs_service.app.deployment_circuit_breaker[0].rollback
    error_message = "Old containers must stay until the new ones are healthy."
  }

  assert {
    condition     = tonumber(aws_lb_target_group.app.deregistration_delay) < jsondecode(aws_ecs_task_definition.app.container_definitions)[0].stopTimeout
    error_message = "A container must live until its last requests are done."
  }
}

run "one_container_is_refused" {
  command = plan

  variables {
    tasks = { min = 1, max = 1 }
  }

  expect_failures = [var.tasks]
}
