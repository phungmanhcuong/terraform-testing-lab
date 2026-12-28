# A small network for the test
resource "aws_vpc" "this" {
  cidr_block = "10.0.0.0/16"
}

resource "aws_subnet" "this" {
  count             = 4
  vpc_id            = aws_vpc.this.id
  cidr_block        = "10.0.${count.index}.0/24"
  availability_zone = "eu-west-1${count.index % 2 == 0 ? "a" : "b"}"
}

resource "aws_acm_certificate" "this" {
  domain_name       = "shop.example.com"
  validation_method = "DNS"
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
}
