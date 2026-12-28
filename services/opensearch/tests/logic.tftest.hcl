mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
}

variables {
  name            = "orders"
  client_role_arn = "arn:aws:iam::111122223333:role/orders"
}

run "data_is_encrypted_everywhere" {
  command = plan

  assert {
    condition     = one(aws_opensearch_domain.this.encrypt_at_rest).enabled && one(aws_opensearch_domain.this.node_to_node_encryption).enabled
    error_message = "Data must be encrypted on disk and between nodes."
  }

  assert {
    condition     = one(aws_opensearch_domain.this.domain_endpoint_options).enforce_https && startswith(one(aws_opensearch_domain.this.domain_endpoint_options).tls_security_policy, "Policy-Min-TLS-1-2")
    error_message = "Only HTTPS with TLS 1.2 or newer."
  }
}

run "only_the_client_role_has_access" {
  command = plan

  assert {
    condition     = one(one(data.aws_iam_policy_document.access.statement).principals).identifiers == toset([var.client_role_arn])
    error_message = "Only the client role may use the domain."
  }
}

run "one_node_has_no_zone_setting" {
  command = plan

  assert {
    condition     = !aws_opensearch_domain.this.cluster_config[0].zone_awareness_enabled
    error_message = "One node cannot be spread over zones."
  }
}

run "two_nodes_are_in_two_zones" {
  command = plan

  variables {
    nodes = 2
  }

  assert {
    condition     = aws_opensearch_domain.this.cluster_config[0].zone_awareness_enabled
    error_message = "Two nodes must be in two zones."
  }
}

run "longest_name_is_accepted" {
  command = plan

  variables {
    name = "a234567890123456789012345678"
  }
}

run "too_long_name_is_refused" {
  command = plan

  variables {
    name = "a2345678901234567890123456789"
  }

  expect_failures = [var.name]
}
