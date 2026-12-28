# What exists before the servers: network, load balancer, profile, and an image that the simulator knows.
resource "aws_vpc" "this" {
  cidr_block = "10.0.0.0/16"
}

resource "aws_subnet" "this" {
  count             = 2
  vpc_id            = aws_vpc.this.id
  cidr_block        = "10.0.${count.index}.0/24"
  availability_zone = "eu-west-1${count.index == 0 ? "a" : "b"}"
}

resource "aws_security_group" "balancer" {
  name   = "balancer"
  vpc_id = aws_vpc.this.id
}

resource "aws_lb_target_group" "this" {
  name     = "shop"
  vpc_id   = aws_vpc.this.id
  protocol = "HTTP"
  port     = 8080
}

resource "aws_iam_role" "server" {
  name = "shop-server"

  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "ec2.amazonaws.com" } }]
  })
}

resource "aws_iam_instance_profile" "server" {
  name = "shop-server"
  role = aws_iam_role.server.name
}

data "aws_ami" "any" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  # The simulator starts every server from this disk, whatever the image says.
  filter {
    name   = "root-device-name"
    values = ["/dev/sda1"]
  }
}

output "network" {
  value = {
    vpc_id            = aws_vpc.this.id
    subnets           = aws_subnet.this[*].id
    balancer_group_id = aws_security_group.balancer.id
    target_group_arn  = aws_lb_target_group.this.arn
  }
}

output "image" {
  value = { id = data.aws_ami.any.id, root_device = data.aws_ami.any.root_device_name }
}
