mock_provider "aws" {}

variables {
  name = "orders-files"
}

run "nothing_can_be_public" {
  command = plan

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.this.block_public_acls,
      aws_s3_bucket_public_access_block.this.block_public_policy,
      aws_s3_bucket_public_access_block.this.ignore_public_acls,
      aws_s3_bucket_public_access_block.this.restrict_public_buckets,
    ])
    error_message = "All four public access blocks must be on."
  }
}

run "old_versions_are_kept_for_a_time" {
  command = plan

  assert {
    condition     = aws_s3_bucket_versioning.this.versioning_configuration[0].status == "Enabled"
    error_message = "Versioning must be on."
  }

  assert {
    condition     = try(aws_s3_bucket_lifecycle_configuration.this.rule[0].noncurrent_version_expiration[0].noncurrent_days, 0) == 90
    error_message = "Old versions must be deleted after 90 days."
  }
}

run "current_files_are_never_deleted" {
  command = plan

  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.this.rule[0].expiration) == 0
    error_message = "The rule must not delete current files."
  }
}

run "name_with_capital_letters_is_refused" {
  command = plan

  variables {
    name = "Orders_Files"
  }

  expect_failures = [var.name]
}
