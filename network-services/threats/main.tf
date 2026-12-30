# GuardDuty: looks for attacks, and keeps silent about what we know
terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "name" { type = string }

variable "every" {
  type    = string
  default = "SIX_HOURS"
}

resource "aws_guardduty_detector" "main" {
  enable                       = true
  finding_publishing_frequency = var.every
}

resource "aws_guardduty_detector_feature" "s3" {
  detector_id = aws_guardduty_detector.main.id
  name        = "S3_DATA_EVENTS"
  status      = "DISABLED"
}

resource "aws_s3_bucket" "lists" {
  bucket        = var.name
  force_destroy = true
}

resource "aws_s3_object" "offices" {
  bucket  = aws_s3_bucket.lists.id
  key     = "offices.txt"
  content = "192.0.2.0/24\n"
}

resource "aws_guardduty_ipset" "offices" {
  detector_id = aws_guardduty_detector.main.id
  name        = "offices"
  format      = "TXT"
  location    = "https://s3.amazonaws.com/${aws_s3_object.offices.bucket}/${aws_s3_object.offices.key}"
  activate    = false
}

resource "aws_guardduty_filter" "small" {
  detector_id = aws_guardduty_detector.main.id
  name        = "small"
  action      = "ARCHIVE"
  rank        = 1

  finding_criteria {
    criterion {
      field     = "severity"
      less_than = "4"
    }
    criterion {
      field  = "region"
      equals = ["us-west-2"]
    }
  }
}

output "detector" { value = aws_guardduty_detector.main.id }
