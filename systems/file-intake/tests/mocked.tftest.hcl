mock_provider "aws" {
  mock_resource "aws_sqs_queue" {
    defaults = { arn = "arn:aws:sqs:eu-west-1:111122223333:invented" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::invented" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
}

variables {
  name = "shop-files"
}

run "results_do_not_start_the_worker_again" {
  command = apply

  assert {
    condition     = one(aws_s3_bucket_notification.files.queue).filter_prefix == "in/" && !startswith(output.worker_settings.RESULTS, "in/")
    error_message = "A result file must not start the worker: that is an endless loop."
  }

  assert {
    condition     = one(aws_s3_bucket_notification.files.queue).events == toset(["s3:ObjectCreated:*"])
    error_message = "Only new files are work."
  }
}

run "each_file_is_done_once" {
  command = apply

  variables {
    worker_seconds = 100
  }

  assert {
    condition     = aws_sqs_queue.work.visibility_timeout_seconds >= 600
    error_message = "A message must stay hidden while the worker is busy."
  }

  assert {
    condition     = aws_dynamodb_table.done.hash_key == "file"
    error_message = "The worker remembers finished files in the column file."
  }
}

run "broken_files_are_put_aside" {
  command = apply

  assert {
    condition     = jsondecode(aws_sqs_queue.work.redrive_policy).maxReceiveCount == 3
    error_message = "A broken file must leave the queue after 3 tries."
  }
}
