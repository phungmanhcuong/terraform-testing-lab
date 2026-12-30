# An order takes stock and money. If one step fails, the steps before it are undone.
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

variable "role_arn" {
  description = "Role of the workflow, made elsewhere"
  type        = string
}

#trivy:ignore:AWS-0025
resource "aws_dynamodb_table" "this" {
  for_each     = toset(["stock", "money", "orders"])
  name         = "${var.name}-${each.key}"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "id"

  attribute {
    name = "id"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }
}

locals {
  update = "arn:aws:states:::dynamodb:updateItem"
  put    = "arn:aws:states:::dynamodb:putItem"

  retry = [{
    ErrorEquals     = ["DynamoDB.ProvisionedThroughputExceededException", "DynamoDB.InternalServerErrorException"]
    IntervalSeconds = 1
    MaxAttempts     = 3
    BackoffRate     = 2
  }]

  # Takes from stock or money, but never below zero
  take = {
    stock = { key = "$.item", amount = "States.Format('{}', $.quantity)" }
    money = { key = "$.customer", amount = "States.Format('{}', $.price)" }
  }

  steps = {
    Register = {
      Type     = "Task"
      Resource = local.put
      Parameters = {
        TableName           = aws_dynamodb_table.this["orders"].name
        Item                = { id = { "S.$" = "$.id" }, status = { S = "started" } }
        ConditionExpression = "attribute_not_exists(id)"
      }
      ResultPath = null
      Retry      = local.retry
      Next       = "TakeStock"
    }

    TakeStock = {
      Type     = "Task"
      Resource = local.update
      Parameters = {
        TableName                 = aws_dynamodb_table.this["stock"].name
        Key                       = { id = { "S.$" = local.take.stock.key } }
        UpdateExpression          = "SET amount = amount - :n"
        ConditionExpression       = "amount >= :n"
        ExpressionAttributeValues = { ":n" = { "N.$" = local.take.stock.amount } }
      }
      ResultPath = null
      Retry      = local.retry
      Catch      = [{ ErrorEquals = ["States.ALL"], ResultPath = "$.error", Next = "Refuse" }]
      Next       = "TakeMoney"
    }

    TakeMoney = {
      Type     = "Task"
      Resource = local.update
      Parameters = {
        TableName                 = aws_dynamodb_table.this["money"].name
        Key                       = { id = { "S.$" = local.take.money.key } }
        UpdateExpression          = "SET amount = amount - :n"
        ConditionExpression       = "amount >= :n"
        ExpressionAttributeValues = { ":n" = { "N.$" = local.take.money.amount } }
      }
      ResultPath = null
      Retry      = local.retry
      Catch      = [{ ErrorEquals = ["States.ALL"], ResultPath = "$.error", Next = "ReturnStock" }]
      Next       = "Confirm"
    }

    Confirm = {
      Type     = "Task"
      Resource = local.put
      Parameters = {
        TableName = aws_dynamodb_table.this["orders"].name
        Item      = { id = { "S.$" = "$.id" }, status = { S = "confirmed" } }
      }
      Retry = local.retry
      End   = true
    }

    ReturnStock = {
      Type     = "Task"
      Resource = local.update
      Parameters = {
        TableName                 = aws_dynamodb_table.this["stock"].name
        Key                       = { id = { "S.$" = local.take.stock.key } }
        UpdateExpression          = "SET amount = amount + :n"
        ExpressionAttributeValues = { ":n" = { "N.$" = local.take.stock.amount } }
      }
      ResultPath = null
      Retry      = local.retry
      Next       = "Refuse"
    }

    Refuse = {
      Type     = "Task"
      Resource = local.put
      Parameters = {
        TableName = aws_dynamodb_table.this["orders"].name
        Item      = { id = { "S.$" = "$.id" }, status = { S = "refused" } }
      }
      ResultPath = null
      Retry      = local.retry
      Next       = "Refused"
    }

    Refused = {
      Type  = "Fail"
      Error = "OrderRefused"
    }
  }
}

resource "aws_sfn_state_machine" "this" {
  name       = var.name
  role_arn   = var.role_arn
  definition = jsonencode({ StartAt = "Register", TimeoutSeconds = 300, States = local.steps })
}

output "definition" {
  description = "The workflow"
  value       = aws_sfn_state_machine.this.definition
}

output "tables" {
  description = "Names of the three tables"
  value       = { for k, t in aws_dynamodb_table.this : k => t.name }
}

output "workflow_arn" {
  description = "Start orders here"
  value       = aws_sfn_state_machine.this.arn
}
