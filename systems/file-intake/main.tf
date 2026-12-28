# A CSV file is uploaded, a worker counts its lines, and writes a result file next to it.
terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "name" {
  description = "Name of the bucket, and start of the other names"
  type        = string
}

variable "worker_seconds" {
  description = "Longest time for one file"
  type        = number
  default     = 60
}

locals {
  incoming = "in/"
  results  = "out/"
}

#trivy:ignore:AWS-0132 trivy:ignore:AWS-0089
resource "aws_s3_bucket" "files" {
  bucket = var.name
}

resource "aws_s3_bucket_public_access_block" "files" {
  bucket                  = aws_s3_bucket.files.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

#trivy:ignore:AWS-0090
resource "aws_s3_bucket_versioning" "files" {
  bucket = aws_s3_bucket.files.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_sqs_queue" "failed" {
  name                      = "${var.name}-failed"
  sqs_managed_sse_enabled   = true
  message_retention_seconds = 1209600
}

resource "aws_sqs_queue" "work" {
  name                       = "${var.name}-work"
  sqs_managed_sse_enabled    = true
  visibility_timeout_seconds = var.worker_seconds * 6

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.failed.arn
    maxReceiveCount     = 3
  })
}

resource "aws_sqs_queue_policy" "bucket_may_send" {
  queue_url = aws_sqs_queue.work.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sqs:SendMessage"
      Resource  = aws_sqs_queue.work.arn
      Principal = { Service = "s3.amazonaws.com" }
      Condition = { ArnEquals = { "aws:SourceArn" = aws_s3_bucket.files.arn } }
    }]
  })
}

resource "aws_s3_bucket_notification" "files" {
  bucket = aws_s3_bucket.files.id

  queue {
    queue_arn     = aws_sqs_queue.work.arn
    events        = ["s3:ObjectCreated:*"]
    filter_prefix = local.incoming
    filter_suffix = ".csv"
  }

  depends_on = [aws_sqs_queue_policy.bucket_may_send]
}

#trivy:ignore:AWS-0025
resource "aws_dynamodb_table" "done" {
  name         = "${var.name}-done"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "file"

  attribute {
    name = "file"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }
}

data "aws_iam_policy_document" "worker" {
  statement {
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${var.name}/${local.incoming}*"]
  }

  statement {
    actions   = ["s3:PutObject"]
    resources = ["arn:aws:s3:::${var.name}/${local.results}*"]
  }
}

output "worker_policy" {
  description = "Rights that the worker needs for files"
  value       = data.aws_iam_policy_document.worker.json
}

output "worker_settings" {
  description = "Environment of the worker"
  value = {
    BUCKET  = aws_s3_bucket.files.id
    QUEUE   = aws_sqs_queue.work.url
    TABLE   = aws_dynamodb_table.done.name
    RESULTS = local.results
  }
}
