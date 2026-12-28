# Starts <flow>.py with some values and returns what it found.
terraform {
  required_providers {
    external = { source = "hashicorp/external" }
  }
}

variable "step" { type = string }
variable "with" { type = map(string) }

data "external" "flow" {
  program = ["python", "${path.module}/flow.py", var.step]
  query   = var.with
}

output "found" { value = data.external.flow.result }
