# Creates the service on AWS with the pipeline's own role, uses it, and removes it.
provider "aws" {
  region = "us-east-1"
  default_tags {
    tags = { purpose = "terraform-ci-testing-lab" }
  }
}

run "service_is_created" {
  command = apply
}

run "item_is_written" {
  command = apply

  module {
    source = "./tests/probe"
  }

  variables {
    function_name = run.service_is_created.function_name
  }

  assert {
    condition     = output.found == "item-1"
    error_message = "The function did not return the item it wrote."
  }
}
