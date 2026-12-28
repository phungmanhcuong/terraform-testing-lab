mock_provider "aws" {
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:eu-west-1:111122223333:log-group:/trail/shop-trail" }
  }
}

variables {
  name               = "shop-trail"
  account_id         = "111122223333"
  region             = "eu-west-1"
  key_arn            = "arn:aws:kms:eu-west-1:111122223333:key/11111111-2222-3333-4444-555555555555"
  role_arn           = "arn:aws:iam::111122223333:role/trail"
  alert_topic_arn    = "arn:aws:sns:eu-west-1:111122223333:alerts"
  watched_bucket_arn = "arn:aws:s3:::shop-data"
}

run "everything_is_logged" {
  command = apply

  assert {
    condition     = aws_cloudtrail.this.enable_logging && aws_cloudtrail.this.is_multi_region_trail && aws_cloudtrail.this.include_global_service_events
    error_message = "The trail must be on, for all regions, and for global services such as IAM."
  }

  assert {
    condition     = one(aws_cloudtrail.this.event_selector).read_write_type == "All" && one(aws_cloudtrail.this.event_selector).include_management_events
    error_message = "Reading and writing must both be logged."
  }

  assert {
    condition     = one(one(aws_cloudtrail.this.event_selector).data_resource).values == tolist(["arn:aws:s3:::shop-data/"])
    error_message = "Every file access in the watched bucket must be logged. The / at the end is needed."
  }
}

run "nobody_can_change_the_log" {
  command = apply

  assert {
    condition     = aws_cloudtrail.this.enable_log_file_validation && aws_s3_bucket_versioning.log.versioning_configuration[0].status == "Enabled"
    error_message = "A changed or deleted log file must be noticed."
  }

  assert {
    condition     = aws_cloudtrail.this.kms_key_id == var.key_arn
    error_message = "The log files must be encrypted with our own key."
  }

  assert {
    condition     = alltrue([for s in jsondecode(aws_s3_bucket_policy.log.policy).Statement : try(s.Condition.StringEquals["aws:SourceArn"], "") == "arn:aws:cloudtrail:eu-west-1:111122223333:trail/shop-trail"])
    error_message = "Only our own trail may write into the bucket."
  }
}

run "the_log_is_kept" {
  command = apply

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.log.rule[0].expiration[0].days >= 365 && aws_cloudwatch_log_group.log.retention_in_days > 0
    error_message = "Keep the files for a year, but the log group not forever."
  }
}

run "someone_wakes_up" {
  command = apply

  assert {
    condition     = alltrue([for a in aws_cloudwatch_metric_alarm.alert : contains(a.alarm_actions, var.alert_topic_arn) && a.threshold == 1])
    error_message = "The first event must send an alert."
  }

  assert {
    condition     = length(aws_cloudwatch_metric_alarm.alert) == 3
    error_message = "Three things need an alert."
  }
}

run "short_log_is_refused" {
  command = plan

  variables {
    keep_days = 30
  }

  expect_failures = [var.keep_days]
}
