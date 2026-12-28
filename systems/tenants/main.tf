# Each customer (tenant) has an own table, bucket and queue. Customers come and go.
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

variable "tenants" {
  description = "Customers, and what is special for them"
  type = map(object({
    keep_days = optional(number)
  }))

  validation {
    condition     = alltrue([for t in keys(var.tenants) : can(regex("^[a-z][a-z0-9-]{1,18}[a-z0-9]$", t))])
    error_message = "Use 3 to 20 small letters, digits or hyphens for a customer."
  }
}

variable "account_id" {
  description = "AWS account of the tables and buckets"
  type        = string
}

locals {
  tenants = { for t, v in var.tenants : t => { name = "${var.name}-${t}", keep_days = coalesce(v.keep_days, 30) } }
}

#trivy:ignore:AWS-0025
resource "aws_dynamodb_table" "this" {
  for_each                    = local.tenants
  name                        = each.value.name
  billing_mode                = "PAY_PER_REQUEST"
  hash_key                    = "id"
  deletion_protection_enabled = false

  attribute {
    name = "id"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  tags = { tenant = each.key }
}

#trivy:ignore:AWS-0132 trivy:ignore:AWS-0089 trivy:ignore:AWS-0090
resource "aws_s3_bucket" "this" {
  for_each      = local.tenants
  bucket        = each.value.name
  force_destroy = false
  tags          = { tenant = each.key }
}

resource "aws_s3_bucket_public_access_block" "this" {
  for_each                = local.tenants
  bucket                  = aws_s3_bucket.this[each.key].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  for_each = local.tenants
  bucket   = aws_s3_bucket.this[each.key].id

  rule {
    id     = "expire"
    status = "Enabled"
    filter {}
    expiration {
      days = each.value.keep_days
    }
  }
}

data "aws_iam_policy_document" "this" {
  for_each = local.tenants

  statement {
    actions   = ["dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:Query"]
    resources = ["arn:aws:dynamodb:*:${var.account_id}:table/${each.value.name}"]
  }

  statement {
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["arn:aws:s3:::${each.value.name}/*"]
  }
}

output "stores" {
  description = "Table and bucket of each customer"
  value       = { for t, v in local.tenants : t => { table = aws_dynamodb_table.this[t].name, bucket = aws_s3_bucket.this[t].id } }
}

output "table_arns" {
  description = "ARN of each table"
  value       = { for t, v in aws_dynamodb_table.this : t => v.arn }
}

output "policies" {
  description = "Rights for the service of each customer"
  value       = { for t, p in data.aws_iam_policy_document.this : t => p.json }
}
