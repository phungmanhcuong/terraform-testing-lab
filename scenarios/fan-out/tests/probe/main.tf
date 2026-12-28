terraform {
  required_providers {
    external = { source = "hashicorp/external" }
  }
}

variable "topic_arn" { type = string }
variable "queue_urls" { type = map(string) }

data "external" "messages" {
  program = ["bash", "${path.module}/send-and-read.sh", var.topic_arn, var.queue_urls["billing"], var.queue_urls["search"]]
}

output "billing" { value = data.external.messages.result.billing }
output "search" { value = data.external.messages.result.search }
