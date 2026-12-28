# A group of servers (EC2) behind a load balancer. Broken ones are replaced, new releases roll out.
terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "name" {
  description = "Start of all names"
  type        = string
}

variable "network" {
  description = "Network and load balancer that exist already"
  type = object({
    vpc_id            = string
    subnets           = list(string)
    balancer_group_id = string
    target_group_arn  = string
  })
}

variable "image" {
  description = "Machine image, and the name of its first disk"
  type        = object({ id = string, root_device = string })
}

variable "release" {
  description = "Release that the servers start"
  type        = string
}

variable "profile" {
  description = "Instance profile, made elsewhere"
  type        = string
}

variable "instance_type" {
  description = "Size of a server. It must fit the processor of the image"
  type        = string
  default     = "t3.micro"
}

variable "servers" {
  description = "Smallest and largest number of servers"
  type        = object({ min = number, max = number })
  default     = { min = 2, max = 6 }

  validation {
    condition     = var.servers.min >= 2 && var.servers.max > var.servers.min
    error_message = "Use at least 2 servers, and leave room to grow."
  }
}

locals {
  port = 8080
}

resource "aws_security_group" "server" {
  name        = "${var.name}-server"
  description = "Servers"
  vpc_id      = var.network.vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "server" {
  security_group_id            = aws_security_group.server.id
  description                  = "From the load balancer"
  referenced_security_group_id = var.network.balancer_group_id
  ip_protocol                  = "tcp"
  from_port                    = local.port
  to_port                      = local.port
}

#trivy:ignore:AWS-0104
resource "aws_vpc_security_group_egress_rule" "server" {
  security_group_id = aws_security_group.server.id
  description       = "HTTPS, for updates and AWS"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_launch_template" "server" {
  name                   = var.name
  image_id               = var.image.id
  instance_type          = var.instance_type
  update_default_version = true
  vpc_security_group_ids = [aws_security_group.server.id]

  user_data = base64encode(<<-START
    #!/bin/bash
    export PORT=${local.port} RELEASE=${var.release}
    exec /opt/shop/start
  START
  )

  iam_instance_profile {
    name = var.profile
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = var.image.root_device
    ebs {
      volume_type           = "gp3"
      volume_size           = 20
      encrypted             = true
      delete_on_termination = true
    }
  }
}

resource "aws_autoscaling_group" "server" {
  name                      = var.name
  min_size                  = var.servers.min
  max_size                  = var.servers.max
  desired_capacity          = var.servers.min
  vpc_zone_identifier       = var.network.subnets
  target_group_arns         = [var.network.target_group_arn]
  health_check_type         = "ELB"
  health_check_grace_period = 120

  launch_template {
    id      = aws_launch_template.server.id
    version = aws_launch_template.server.latest_version
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 100
      auto_rollback          = true
    }
  }

  tag {
    key                 = "Name"
    value               = var.name
    propagate_at_launch = true
  }

  lifecycle {
    ignore_changes = [desired_capacity]
  }
}

resource "aws_autoscaling_policy" "processor" {
  name                   = "${var.name}-processor"
  autoscaling_group_name = aws_autoscaling_group.server.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    target_value = 60
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
  }
}

output "group" {
  description = "Name of the group of servers"
  value       = aws_autoscaling_group.server.name
}
