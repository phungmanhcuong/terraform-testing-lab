# A plan on AWS with the pipeline's own role.
provider "aws" {
  region = "us-east-1"
}

run "plan_on_aws" {
  command = plan
}
