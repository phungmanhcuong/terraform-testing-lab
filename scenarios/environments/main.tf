# One database module for development and production. Each environment has its own defaults, and a user may change single values.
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
  description = "Name of the database"
  type        = string
}

variable "environment" {
  description = "development or production"
  type        = string
  validation {
    condition     = contains(["development", "production"], var.environment)
    error_message = "environment must be development or production."
  }
}

variable "settings" {
  description = "Values that differ from the defaults of the environment"
  type = object({
    size        = optional(string)
    standby     = optional(bool)
    backup_days = optional(number)
  })
  default = {}
  validation {
    condition     = var.environment != "production" || try(var.settings.backup_days >= 7, var.settings.backup_days == null)
    error_message = "Production needs backups of at least 7 days."
  }
}

locals {
  defaults = {
    development = { size = "db.t4g.micro", standby = false, backup_days = 1 }
    production  = { size = "db.m7g.large", standby = true, backup_days = 14 }
  }
  changes    = { for k, v in var.settings : k => v if v != null }
  settings   = merge(local.defaults[var.environment], local.changes)
  production = var.environment == "production"
}

resource "aws_db_instance" "this" {
  identifier                          = "${var.name}-${var.environment}"
  engine                              = "postgres"
  engine_version                      = "17"
  instance_class                      = local.settings.size
  multi_az                            = local.settings.standby
  backup_retention_period             = local.settings.backup_days
  allocated_storage                   = 20
  storage_encrypted                   = true
  username                            = "app"
  manage_master_user_password         = true
  iam_database_authentication_enabled = true
  publicly_accessible                 = false
  deletion_protection                 = local.production
  skip_final_snapshot                 = !local.production
  final_snapshot_identifier           = local.production ? "${var.name}-last" : null
}

output "address" {
  description = "Address of the database"
  value       = aws_db_instance.this.address
}
