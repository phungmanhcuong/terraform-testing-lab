# An order in steps: reserve, pay, ship. If paying fails, the reservation is undone.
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
  description = "Name of the workflow"
  type        = string
}

variable "role_arn" {
  description = "Role the workflow runs with"
  type        = string
}

variable "function_arns" {
  description = "Functions for the steps reserve, pay, ship and undo"
  type        = map(string)
}

locals {
  states = {
    Reserve = {
      Type           = "Task"
      Resource       = var.function_arns["reserve"]
      TimeoutSeconds = 30
      Next           = "Pay"
    }
    Pay = {
      Type           = "Task"
      Resource       = var.function_arns["pay"]
      TimeoutSeconds = 60
      Retry          = [{ ErrorEquals = ["Lambda.TooManyRequestsException"], IntervalSeconds = 2, BackoffRate = 2, MaxAttempts = 4 }]
      Catch          = [{ ErrorEquals = ["States.ALL"], ResultPath = "$.error", Next = "Undo" }]
      Next           = "Ship"
    }
    Ship = {
      Type           = "Task"
      Resource       = var.function_arns["ship"]
      TimeoutSeconds = 30
      End            = true
    }
    Undo = {
      Type           = "Task"
      Resource       = var.function_arns["undo"]
      TimeoutSeconds = 30
      Next           = "OrderFailed"
    }
    OrderFailed = {
      Type  = "Fail"
      Error = "PaymentFailed"
    }
  }
}

resource "aws_sfn_state_machine" "this" {
  name     = var.name
  role_arn = var.role_arn
  type     = "STANDARD"

  definition = jsonencode({
    StartAt = "Reserve"
    States  = local.states
  })
}
