# On purpose: the table refuses deletion, so the clean-up must fail. run-aws.sh removes the table afterwards.
provider "aws" {
  region = "us-east-1"
  default_tags {
    tags = { purpose = "terraform-testing-lab" }
  }
}

run "protected_table" {
  command = apply
}
