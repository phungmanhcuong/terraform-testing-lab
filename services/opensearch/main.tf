# A small OpenSearch domain that one IAM role may use.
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
  description = "Name of the domain"
  type        = string
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,27}$", var.name))
    error_message = "name must be 3 to 28 characters: a-z, 0-9 and dashes."
  }
}

variable "client_role_arn" {
  description = "The only role that may use the domain"
  type        = string
}

variable "nodes" {
  description = "Number of data nodes"
  type        = number
  default     = 1
}

data "aws_iam_policy_document" "access" {
  statement {
    actions   = ["es:ESHttp*"]
    resources = ["*"] # this domain: a domain policy covers nothing else

    principals {
      type        = "AWS"
      identifiers = [var.client_role_arn]
    }
  }
}

resource "aws_opensearch_domain" "this" {
  domain_name     = var.name
  engine_version  = "OpenSearch_2.19"
  access_policies = data.aws_iam_policy_document.access.json

  cluster_config {
    instance_type          = "t3.small.search"
    instance_count         = var.nodes
    zone_awareness_enabled = var.nodes > 1

    dynamic "zone_awareness_config" {
      for_each = var.nodes > 1 ? [1] : []
      content {
        availability_zone_count = 2
      }
    }
  }

  ebs_options {
    ebs_enabled = true
    volume_type = "gp3"
    volume_size = 10
  }

  encrypt_at_rest {
    enabled = true
  }

  node_to_node_encryption {
    enabled = true
  }

  domain_endpoint_options {
    enforce_https       = true
    tls_security_policy = "Policy-Min-TLS-1-2-PFS-2023-10"
  }
}

output "endpoint" {
  description = "Address of the domain"
  value       = aws_opensearch_domain.this.endpoint
}
