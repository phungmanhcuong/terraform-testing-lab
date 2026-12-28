# A log of everything that happens in the account (CloudTrail), and an alert for what must never happen.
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
  description = "Name of the trail, and start of the other names"
  type        = string
}

variable "account_id" {
  description = "AWS account of the trail"
  type        = string
}

variable "region" {
  description = "Home region of the trail"
  type        = string
}

variable "key_arn" {
  description = "Key for the log files, made elsewhere"
  type        = string
}

variable "role_arn" {
  description = "Role that writes to CloudWatch, made elsewhere"
  type        = string
}

variable "alert_topic_arn" {
  description = "Topic that wakes someone up"
  type        = string
}

variable "watched_bucket_arn" {
  description = "Bucket where also each file access is logged"
  type        = string
}

variable "keep_days" {
  description = "How long the log files are kept"
  type        = number
  default     = 400

  validation {
    condition     = var.keep_days >= 365
    error_message = "Keep the log for at least one year."
  }
}

locals {
  trail_arn = "arn:aws:cloudtrail:${var.region}:${var.account_id}:trail/${var.name}"

  alerts = {
    root-user     = "{ ($.userIdentity.type = \"Root\") && ($.eventType != \"AwsServiceEvent\") }"
    log-stopped   = "{ ($.eventName = \"StopLogging\") || ($.eventName = \"DeleteTrail\") || ($.eventName = \"UpdateTrail\") }"
    access-denied = "{ ($.errorCode = \"AccessDenied\") || ($.errorCode = \"Client.UnauthorizedOperation\") }"
  }
}

#trivy:ignore:AWS-0089 trivy:ignore:AWS-0163
resource "aws_s3_bucket" "log" {
  bucket = "${var.name}-log"
}

resource "aws_s3_bucket_public_access_block" "log" {
  bucket                  = aws_s3_bucket.log.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "log" {
  bucket = aws_s3_bucket.log.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "log" {
  bucket = aws_s3_bucket.log.id

  rule {
    bucket_key_enabled = true
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = var.key_arn
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "log" {
  bucket = aws_s3_bucket.log.id

  rule {
    id     = "keep"
    status = "Enabled"
    filter {}
    expiration {
      days = var.keep_days
    }
  }
}

resource "aws_s3_bucket_policy" "log" {
  bucket = aws_s3_bucket.log.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "Look"
        Effect    = "Allow"
        Action    = "s3:GetBucketAcl"
        Resource  = "arn:aws:s3:::${var.name}-log"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Condition = { StringEquals = { "aws:SourceArn" = local.trail_arn } }
      },
      {
        Sid       = "Write"
        Effect    = "Allow"
        Action    = "s3:PutObject"
        Resource  = "arn:aws:s3:::${var.name}-log/AWSLogs/${var.account_id}/*"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Condition = { StringEquals = { "aws:SourceArn" = local.trail_arn, "s3:x-amz-acl" = "bucket-owner-full-control" } }
      },
    ]
  })
}

resource "aws_cloudwatch_log_group" "log" {
  name              = "/trail/${var.name}"
  retention_in_days = 90
}

resource "aws_cloudtrail" "this" {
  name                          = var.name
  s3_bucket_name                = aws_s3_bucket.log.id
  kms_key_id                    = var.key_arn
  is_multi_region_trail         = true
  include_global_service_events = true
  enable_log_file_validation    = true
  enable_logging                = true
  cloud_watch_logs_group_arn    = "${aws_cloudwatch_log_group.log.arn}:*"
  cloud_watch_logs_role_arn     = var.role_arn

  event_selector {
    read_write_type           = "All"
    include_management_events = true

    data_resource {
      type   = "AWS::S3::Object"
      values = ["${var.watched_bucket_arn}/"]
    }
  }

  depends_on = [aws_s3_bucket_policy.log]
}

resource "aws_cloudwatch_log_metric_filter" "alert" {
  for_each       = local.alerts
  name           = "${var.name}-${each.key}"
  log_group_name = aws_cloudwatch_log_group.log.name
  pattern        = each.value

  metric_transformation {
    namespace     = var.name
    name          = each.key
    value         = "1"
    default_value = "0"
  }
}

resource "aws_cloudwatch_metric_alarm" "alert" {
  for_each            = local.alerts
  alarm_name          = "${var.name}-${each.key}"
  namespace           = var.name
  metric_name         = aws_cloudwatch_log_metric_filter.alert[each.key].metric_transformation[0].name
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alert_topic_arn]
}

output "trail" {
  description = "Name of the trail"
  value       = aws_cloudtrail.this.name
}

output "log_group" {
  description = "Log group with the events"
  value       = aws_cloudwatch_log_group.log.name
}

output "bucket" {
  description = "Bucket with the log files"
  value       = aws_s3_bucket.log.id
}
