# The key as it was before the change: who may use it, how it gets renewed, and files that are encrypted with it.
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
  description = "Name of the key and of the bucket"
  type        = string
}

variable "account_id" {
  description = "AWS account of the key"
  type        = string
}

variable "admin_role_arn" {
  description = "Role that manages the key, but cannot read data"
  type        = string
}

variable "user_role_arns" {
  description = "Roles that encrypt and decrypt"
  type        = list(string)
}

locals {
  statements = {
    Account = {
      Principal = { AWS = "arn:aws:iam::${var.account_id}:root" }
      Action    = ["kms:Describe*", "kms:Get*", "kms:List*", "kms:PutKeyPolicy"]
    }
    Admins = {
      Principal = { AWS = var.admin_role_arn }
      Action = [
        "kms:Create*", "kms:Describe*", "kms:Enable*", "kms:List*", "kms:Put*", "kms:Update*", "kms:Revoke*",
        "kms:Disable*", "kms:Get*", "kms:Delete*", "kms:TagResource", "kms:UntagResource", "kms:ScheduleKeyDeletion", "kms:CancelKeyDeletion",
      ]
    }
    Users = {
      Principal = { AWS = var.user_role_arns }
      Action    = ["kms:Encrypt", "kms:Decrypt", "kms:GenerateDataKey*"]
      Condition = { StringEquals = { "kms:EncryptionContext:app" = var.name } }
    }
    Look = { # has no data, so it cannot ask for the name of the app
      Principal = { AWS = var.user_role_arns }
      Action    = ["kms:DescribeKey"]
    }
    Services = {
      Principal = { AWS = var.user_role_arns }
      Action    = ["kms:CreateGrant"]
      Condition = { Bool = { "kms:GrantIsForAWSResource" = "true" } }
    }
    Files = { # S3 asks for the key with the name of the bucket, never with the name of the app
      Principal = { AWS = var.user_role_arns }
      Action    = ["kms:Decrypt", "kms:GenerateDataKey*"]
      Condition = { StringLike = { "kms:ViaService" = "s3.*.amazonaws.com" } }
    }
  }
}

resource "aws_kms_key" "this" {
  description             = "Data of ${var.name}"
  enable_key_rotation     = true
  rotation_period_in_days = 365
  deletion_window_in_days = 30

  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [for sid, s in local.statements : merge({ Sid = sid, Effect = "Allow", Resource = "*" }, s)]
  })
}

resource "aws_kms_alias" "this" {
  name          = "alias/${var.name}"
  target_key_id = aws_kms_key.this.key_id
}

#trivy:ignore:AWS-0089 trivy:ignore:AWS-0090
resource "aws_s3_bucket" "this" {
  bucket = var.name
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket                  = aws_s3_bucket.this.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    bucket_key_enabled = true
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.this.arn
    }
  }
}

output "alias" {
  description = "Programs use this name, never the ID of the key"
  value       = aws_kms_alias.this.name
}

output "key_arn" {
  description = "ARN of the key"
  value       = aws_kms_key.this.arn
}

output "bucket" {
  description = "Bucket with encrypted files"
  value       = aws_s3_bucket.this.id
}
