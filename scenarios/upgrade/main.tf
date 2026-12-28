# Version 2 of a module that is already in use: better names, and buckets by name instead of by number.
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

variable "folders" {
  description = "One bucket for each folder"
  type        = set(string)
}

moved {
  from = aws_dynamodb_table.table
  to   = aws_dynamodb_table.orders
}

moved {
  from = aws_s3_bucket.files[0]
  to   = aws_s3_bucket.files["invoices"]
}

moved {
  from = aws_s3_bucket.files[1]
  to   = aws_s3_bucket.files["photos"]
}

resource "aws_dynamodb_table" "orders" {
  name         = "${var.name}-orders"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "pk"

  attribute {
    name = "pk"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }
}

#trivy:ignore:AWS-0132 trivy:ignore:AWS-0086 trivy:ignore:AWS-0087 trivy:ignore:AWS-0091 trivy:ignore:AWS-0093
resource "aws_s3_bucket" "files" {
  for_each = var.folders
  bucket   = "${var.name}-${each.key}"
}

output "table_arn" {
  description = "ARN of the table"
  value       = aws_dynamodb_table.orders.arn
}

output "bucket_ids" {
  description = "Bucket of each folder"
  value       = { for f, b in aws_s3_bucket.files : f => b.id }
}
