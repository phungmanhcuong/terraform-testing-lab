terraform {
  required_providers {
    external = { source = "hashicorp/external" }
  }
}

variable "action" { type = string }
variable "table" { type = string }
variable "bucket" { type = string }

data "external" "data" {
  program = ["bash", "${path.module}/data.sh", var.action, var.table, var.bucket]
}

output "found" { value = data.external.data.result.found }
