# Files and a table with a live copy in a second region.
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
  description = "Start of all names"
  type        = string
}

variable "copy_role_arn" {
  description = "Role S3 uses to copy the files"
  type        = string
}

variable "regions" {
  description = "Main region and copy region"
  type        = object({ main = string, copy = string })
  validation {
    condition     = var.regions.main != var.regions.copy
    error_message = "The copy must be in another region."
  }
}

# S3 encrypts with its own key by default. An own KMS key costs extra and is not needed here.
#trivy:ignore:AWS-0132
resource "aws_s3_bucket" "this" {
  for_each = var.regions
  region   = each.value
  bucket   = "${var.name}-${each.key}"
}

resource "aws_s3_bucket_public_access_block" "this" {
  for_each                = var.regions
  region                  = each.value
  bucket                  = aws_s3_bucket.this[each.key].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "this" {
  for_each = var.regions
  region   = each.value
  bucket   = aws_s3_bucket.this[each.key].id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_replication_configuration" "this" {
  region = var.regions.main
  bucket = aws_s3_bucket.this["main"].id
  role   = var.copy_role_arn

  rule {
    id     = "all-files"
    status = "Enabled"

    filter {}

    delete_marker_replication {
      status = "Enabled"
    }

    destination {
      bucket        = aws_s3_bucket.this["copy"].arn
      storage_class = "STANDARD_IA"
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}

resource "aws_dynamodb_table" "this" {
  region           = var.regions.main
  name             = var.name
  billing_mode     = "PAY_PER_REQUEST"
  hash_key         = "pk"
  stream_enabled   = true
  stream_view_type = "NEW_AND_OLD_IMAGES"

  attribute {
    name = "pk"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  replica {
    region_name            = var.regions.copy
    point_in_time_recovery = true
  }
}

output "buckets" {
  description = "Main bucket and copy bucket"
  value       = { for k, b in aws_s3_bucket.this : k => b.id }
}
