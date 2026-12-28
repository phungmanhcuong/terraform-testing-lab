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
  name = "shop-files"
}

run "aws_provider_accepts_the_plan" {
  command = plan
}

run "worker_reads_incoming_and_writes_results" {
  command = plan

  assert {
    condition = { for s in jsondecode(output.worker_policy).Statement : s.Action => s.Resource } == {
      "s3:GetObject" = "arn:aws:s3:::shop-files/in/*"
      "s3:PutObject" = "arn:aws:s3:::shop-files/out/*"
    }
    error_message = "The worker may read in/ and write out/, nothing else."
  }
}
