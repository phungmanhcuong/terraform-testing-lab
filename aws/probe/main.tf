# Writes one item, then reads it back through the index with the AWS CLI.
terraform {
  required_providers {
    aws      = { source = "hashicorp/aws" }
    external = { source = "hashicorp/external" }
  }
}

variable "table" {
  type = string
}

resource "aws_dynamodb_table_item" "order" {
  table_name = var.table
  hash_key   = "pk"
  item       = jsonencode({ pk = { S = "order-1" }, status = { S = "new" } })
}

data "external" "query" {
  program    = ["bash", "${path.module}/query.sh", var.table]
  depends_on = [aws_dynamodb_table_item.order]
}

output "found" {
  value = data.external.query.result.pk
}
