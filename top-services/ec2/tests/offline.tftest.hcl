# The real AWS provider, with fake keys.
provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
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

run "aws_provider_accepts_the_plan" {
  command = plan
}
