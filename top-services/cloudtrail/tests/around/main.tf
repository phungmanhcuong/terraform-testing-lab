# What exists before the trail: a key, a role that writes to CloudWatch, a topic for alerts, and the bucket that is watched.
variable "name" { type = string }

data "aws_caller_identity" "this" {}
data "aws_region" "this" {}

resource "aws_kms_key" "log" {
  description             = "Log files of ${var.name}"
  deletion_window_in_days = 7

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = "kms:*", Resource = "*", Principal = { AWS = "arn:aws:iam::${data.aws_caller_identity.this.account_id}:root" } },
      { Effect = "Allow", Action = ["kms:GenerateDataKey*", "kms:DescribeKey"], Resource = "*", Principal = { Service = "cloudtrail.amazonaws.com" } },
    ]
  })
}

resource "aws_iam_role" "log" {
  name = "${var.name}-writer"

  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "cloudtrail.amazonaws.com" } }]
  })
}

resource "aws_iam_role_policy" "log" {
  name = "write"
  role = aws_iam_role.log.id

  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "arn:aws:logs:*:*:log-group:/trail/${var.name}:*" }]
  })
}

resource "aws_sns_topic" "alerts" {
  name = "${var.name}-alerts"
}

resource "aws_s3_bucket" "watched" {
  bucket = "${var.name}-watched"
}

output "account_id" { value = data.aws_caller_identity.this.account_id }
output "region" { value = data.aws_region.this.region }
output "key_arn" { value = aws_kms_key.log.arn }
output "topic_arn" { value = aws_sns_topic.alerts.arn }
output "bucket_arn" { value = aws_s3_bucket.watched.arn }

output "role_arn" {
  value      = aws_iam_role.log.arn
  depends_on = [aws_iam_role_policy.log]
}
