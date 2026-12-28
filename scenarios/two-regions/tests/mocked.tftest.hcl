mock_provider "aws" {
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::invented" }
  }
}

variables {
  name          = "shop-files"
  copy_role_arn = "arn:aws:iam::111122223333:role/copy"
  regions       = { main = "eu-west-1", copy = "eu-central-1" }
}

run "copy_is_in_the_other_region" {
  command = apply

  assert {
    condition     = aws_s3_bucket.this["main"].region == "eu-west-1" && aws_s3_bucket.this["copy"].region == "eu-central-1"
    error_message = "The copy must be in the other region."
  }

  assert {
    condition     = one(aws_dynamodb_table.this.replica).region_name == "eu-central-1"
    error_message = "The table needs a copy in the other region."
  }
}

run "files_and_deletions_are_copied" {
  command = apply

  assert {
    condition     = aws_s3_bucket_replication_configuration.this.rule[0].status == "Enabled"
    error_message = "Copying must be on."
  }

  assert {
    condition     = try(aws_s3_bucket_replication_configuration.this.rule[0].delete_marker_replication[0].status, "") == "Enabled"
    error_message = "A deleted file must also disappear from the copy."
  }
}

run "both_sides_can_be_restored" {
  command = apply

  assert {
    condition     = alltrue([for v in aws_s3_bucket_versioning.this : v.versioning_configuration[0].status == "Enabled"]) && length(aws_s3_bucket_versioning.this) == 2
    error_message = "Both buckets need versions."
  }

  assert {
    condition     = aws_dynamodb_table.this.point_in_time_recovery[0].enabled && one(aws_dynamodb_table.this.replica).point_in_time_recovery
    error_message = "Both tables need recovery."
  }
}

run "settings_go_to_the_region_of_their_bucket" {
  command = apply

  assert {
    condition     = alltrue([for k, r in var.regions : aws_s3_bucket_versioning.this[k].region == r && aws_s3_bucket_public_access_block.this[k].region == r])
    error_message = "A setting without a region goes to the default region, where the bucket does not exist."
  }
}

run "same_region_twice_is_refused" {
  command = plan

  variables {
    regions = { main = "eu-west-1", copy = "eu-west-1" }
  }

  expect_failures = [var.regions]
}
