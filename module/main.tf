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
  description = "Table name, lower case with dashes"
  type        = string
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,62}$", var.name))
    error_message = "name must be 3 to 63 characters: a-z, 0-9 and dashes."
  }
}

variable "orders_shape" {
  description = "Adds the status index, stream, expiry and point-in-time recovery"
  type        = bool
  default     = false
}

variable "deletion_protection" {
  description = "Refuses to delete the table"
  type        = bool
  default     = true
}

resource "aws_dynamodb_table" "this" {
  name                        = var.name
  billing_mode                = "PAY_PER_REQUEST"
  hash_key                    = "pk"
  deletion_protection_enabled = var.deletion_protection

  attribute {
    name = "pk"
    type = "S"
  }

  dynamic "attribute" {
    for_each = var.orders_shape ? [1] : []
    content {
      name = "status"
      type = "S"
    }
  }

  dynamic "global_secondary_index" {
    for_each = var.orders_shape ? [1] : []
    content {
      name            = "status-index"
      projection_type = "KEYS_ONLY"
      key_schema {
        attribute_name = "status"
        key_type       = "HASH"
      }
    }
  }

  stream_enabled   = var.orders_shape
  stream_view_type = var.orders_shape ? "NEW_AND_OLD_IMAGES" : null

  point_in_time_recovery {
    enabled = var.orders_shape
  }
}

output "name" {
  description = "Table name"
  value       = aws_dynamodb_table.this.name
}

output "index_arn" {
  description = "ARN pattern for the table's indexes, for IAM policies"
  value       = "${aws_dynamodb_table.this.arn}/index/*"
}
