# The old version of the module: this is what already exists.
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
  type        = list(string)
}

resource "aws_dynamodb_table" "table" {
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

resource "aws_s3_bucket" "files" {
  count  = length(var.folders)
  bucket = "${var.name}-${var.folders[count.index]}"
}

output "table_arn" {
  description = "ARN of the table"
  value       = aws_dynamodb_table.table.arn
}

output "bucket_ids" {
  description = "Bucket of each folder"
  value       = { for i, f in var.folders : f => aws_s3_bucket.files[i].id }
}
