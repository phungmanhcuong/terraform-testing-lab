# A small network for the test, with everything that AWS wants to see before it makes a load balancer and containers
variable "name" { type = string }

resource "aws_vpc" "this" {
  cidr_block = "10.0.0.0/16"
}

resource "aws_subnet" "this" {
  count             = 4
  vpc_id            = aws_vpc.this.id
  cidr_block        = "10.0.${count.index}.0/24"
  availability_zone = "eu-west-1${count.index % 2 == 0 ? "a" : "b"}"
}

# Without a way to the internet, AWS refuses a public load balancer.
resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
}

# Self-made and imported: a requested certificate would have to be confirmed by the owner of the address first.
resource "tls_private_key" "this" {
  algorithm = "RSA"
}

resource "tls_self_signed_cert" "this" {
  private_key_pem       = tls_private_key.this.private_key_pem
  validity_period_hours = 24
  allowed_uses          = ["server_auth"]

  subject {
    common_name = "shop.example.com"
  }
}

resource "aws_acm_certificate" "this" {
  private_key      = tls_private_key.this.private_key_pem
  certificate_body = tls_self_signed_cert.this.cert_pem
}

resource "aws_iam_role" "this" {
  for_each = toset(["start", "app"])
  name     = "${var.name}-${each.key}"

  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "ecs-tasks.amazonaws.com" } }]
  })
}

output "roles" {
  value = { for k, r in aws_iam_role.this : k => r.arn }
}

output "certificate_arn" {
  value = aws_acm_certificate.this.arn
}

output "network" {
  value = {
    vpc_id          = aws_vpc.this.id
    public_subnets  = slice(aws_subnet.this[*].id, 0, 2)
    private_subnets = slice(aws_subnet.this[*].id, 2, 4)
  }

  depends_on = [aws_internet_gateway.this]
}
