# What the recorded module does not have: more kinds of rules, keys, versions, logs in S3, and other things to protect
terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "name" { type = string }

variable "step" {
  type    = number
  default = 1
}

locals {
  tags = { step = tostring(var.step) }
}

resource "aws_wafv2_ip_set" "bad" {
  name               = "${var.name}-bad"
  description        = "step ${var.step}"
  scope              = "REGIONAL"
  ip_address_version = "IPV6"
  addresses          = var.step == 1 ? ["2001:db8:1::/48"] : ["2001:db8:1::/48", "2001:db8:2::/48"]
  tags               = local.tags
}

resource "aws_wafv2_regex_pattern_set" "paths" {
  name  = "${var.name}-paths"
  scope = "REGIONAL"
  tags  = local.tags

  regular_expression {
    regex_string = var.step == 1 ? "^/one" : "^/two"
  }
}

resource "aws_wafv2_rule_group" "own" {
  name     = "${var.name}-own"
  scope    = "REGIONAL"
  capacity = 200
  tags     = local.tags

  custom_response_body {
    key          = "sorry"
    content      = "Not today"
    content_type = "TEXT_PLAIN"
  }

  rule {
    name     = "words"
    priority = 1

    action {
      block {
        custom_response {
          response_code            = 403
          custom_response_body_key = "sorry"
        }
      }
    }

    rule_label {
      name = "words"
    }

    statement {
      and_statement {
        statement {
          byte_match_statement {
            search_string         = "step-${var.step}"
            positional_constraint = "CONTAINS"
            field_to_match {
              single_header {
                name = "x-step"
              }
            }
            text_transformation {
              priority = 0
              type     = "NONE"
            }
          }
        }
        statement {
          not_statement {
            statement {
              geo_match_statement {
                country_codes = ["CH", "VN"]
              }
            }
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "words"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "attacks"
    priority = 2

    action {
      count {}
    }

    statement {
      or_statement {
        statement {
          sqli_match_statement {
            field_to_match {
              all_query_arguments {}
            }
            text_transformation {
              priority = 0
              type     = "URL_DECODE"
            }
          }
        }
        statement {
          xss_match_statement {
            field_to_match {
              body {
                oversize_handling = "CONTINUE"
              }
            }
            text_transformation {
              priority = 0
              type     = "HTML_ENTITY_DECODE"
            }
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "attacks"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "labelled"
    priority = 3

    action {
      captcha {}
    }

    statement {
      label_match_statement {
        scope = "LABEL"
        key   = "words"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = false
      metric_name                = "labelled"
      sampled_requests_enabled   = false
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "own"
    sampled_requests_enabled   = true
  }
}

resource "aws_wafv2_web_acl" "main" {
  name          = var.name
  description   = "step ${var.step}"
  scope         = "REGIONAL"
  token_domains = ["shop.example.com"]
  tags          = local.tags

  default_action {
    allow {
      custom_request_handling {
        insert_header {
          name  = "x-checked"
          value = "yes"
        }
      }
    }
  }

  captcha_config {
    immunity_time_property {
      immunity_time = 120
    }
  }

  association_config {
    request_body {
      api_gateway {
        default_size_inspection_limit = "KB_64"
      }
    }
  }

  rule {
    name     = "robots"
    priority = 10

    override_action {
      count {}
    }

    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesBotControlRuleSet"
        vendor_name = "AWS"

        managed_rule_group_configs {
          aws_managed_rules_bot_control_rule_set {
            inspection_level        = "TARGETED"
            enable_machine_learning = true
          }
        }

        rule_action_override {
          name = "CategoryMonitoring"
          action_to_use {
            allow {}
          }
        }

        scope_down_statement {
          byte_match_statement {
            search_string         = "/shop"
            positional_constraint = "STARTS_WITH"
            field_to_match {
              uri_path {}
            }
            text_transformation {
              priority = 0
              type     = "NONE"
            }
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "robots"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "slow-down"
    priority = 20

    action {
      challenge {}
    }

    statement {
      rate_based_statement {
        limit                 = 500 * var.step
        evaluation_window_sec = 120
        aggregate_key_type    = "CUSTOM_KEYS"

        custom_key {
          ip {}
        }
        custom_key {
          header {
            name = "x-user"
            text_transformation {
              priority = 0
              type     = "NONE"
            }
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "slow"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "bad"
    priority = 30

    action {
      block {}
    }

    statement {
      ip_set_reference_statement {
        arn = aws_wafv2_ip_set.bad.arn
        ip_set_forwarded_ip_config {
          header_name       = "X-Forwarded-For"
          position          = "ANY"
          fallback_behavior = "NO_MATCH"
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "bad"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "all"
    sampled_requests_enabled   = true
  }
}

# --- rules that live outside of their web ACL

resource "aws_wafv2_web_acl" "open" {
  name  = "${var.name}-open"
  scope = "REGIONAL"

  default_action {
    allow {}
  }

  visibility_config {
    cloudwatch_metrics_enabled = false
    metric_name                = "open"
    sampled_requests_enabled   = false
  }

  lifecycle {
    ignore_changes = [rule]
  }
}

resource "aws_wafv2_web_acl_rule" "paths" {
  name        = "paths"
  priority    = 1
  web_acl_arn = aws_wafv2_web_acl.open.arn

  action {
    block {}
  }

  statement {
    regex_pattern_set_reference_statement {
      arn = aws_wafv2_regex_pattern_set.paths.arn
      field_to_match {
        uri_path {}
      }
      text_transformation {
        priority = 0
        type     = "NONE"
      }
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "paths"
    sampled_requests_enabled   = true
  }
}

resource "aws_wafv2_web_acl_rule_group_association" "own" {
  rule_name   = "own"
  priority    = 100
  web_acl_arn = aws_wafv2_web_acl.open.arn

  rule_group_reference {
    arn = aws_wafv2_rule_group.own.arn
  }

  depends_on = [aws_wafv2_web_acl_rule.paths]
}

# --- what is protected: an API, users, and a GraphQL API

resource "aws_api_gateway_rest_api" "main" {
  name = var.name
}

resource "aws_api_gateway_method" "main" {
  rest_api_id   = aws_api_gateway_rest_api.main.id
  resource_id   = aws_api_gateway_rest_api.main.root_resource_id
  http_method   = "GET"
  authorization = "NONE"
}

resource "aws_api_gateway_integration" "main" {
  rest_api_id = aws_api_gateway_rest_api.main.id
  resource_id = aws_api_gateway_rest_api.main.root_resource_id
  http_method = aws_api_gateway_method.main.http_method
  type        = "MOCK"
}

resource "aws_api_gateway_deployment" "main" {
  rest_api_id = aws_api_gateway_rest_api.main.id
  depends_on  = [aws_api_gateway_integration.main]
}

resource "aws_api_gateway_stage" "main" {
  rest_api_id   = aws_api_gateway_rest_api.main.id
  deployment_id = aws_api_gateway_deployment.main.id
  stage_name    = "live"
}

resource "aws_cognito_user_pool" "main" {
  name = var.name
}

resource "aws_appsync_graphql_api" "main" {
  name                = var.name
  authentication_type = "API_KEY"
}

resource "aws_wafv2_web_acl_association" "api" {
  resource_arn = aws_api_gateway_stage.main.arn
  web_acl_arn  = aws_wafv2_web_acl.main.arn
}

resource "aws_wafv2_web_acl_association" "users" {
  resource_arn = aws_cognito_user_pool.main.arn
  web_acl_arn  = aws_wafv2_web_acl.main.arn
}

resource "aws_wafv2_web_acl_association" "graph" {
  resource_arn = aws_appsync_graphql_api.main.arn
  web_acl_arn  = var.step == 1 ? aws_wafv2_web_acl.main.arn : aws_wafv2_web_acl.open.arn
}

# --- logs, and a key for programs

resource "aws_s3_bucket" "logs" {
  bucket        = "aws-waf-logs-${var.name}-parts"
  force_destroy = true # AWS writes a folder into it at once
}

resource "aws_wafv2_web_acl_logging_configuration" "main" {
  resource_arn            = aws_wafv2_web_acl.main.arn
  log_destination_configs = [aws_s3_bucket.logs.arn]

  redacted_fields {
    single_header {
      name = "authorization"
    }
  }

  logging_filter {
    default_behavior = "DROP"

    filter {
      behavior    = "KEEP"
      requirement = "MEETS_ANY"

      condition {
        action_condition {
          action = var.step == 1 ? "BLOCK" : "COUNT"
        }
      }
    }
  }
}

resource "aws_wafv2_api_key" "main" {
  scope         = "REGIONAL"
  token_domains = ["shop.example.com"]
}

# --- for CloudFront

resource "aws_wafv2_ip_set" "world" {
  name               = "${var.name}-world"
  scope              = "CLOUDFRONT"
  ip_address_version = "IPV4"
  addresses          = []
}

resource "aws_wafv2_web_acl" "world" {
  name  = "${var.name}-world"
  scope = "CLOUDFRONT"

  default_action {
    block {}
  }

  visibility_config {
    cloudwatch_metrics_enabled = false
    metric_name                = "world"
    sampled_requests_enabled   = false
  }
}

# --- reading

data "aws_wafv2_web_acl" "main" {
  name       = var.name
  scope      = "REGIONAL"
  depends_on = [aws_wafv2_web_acl.main]
}

data "aws_wafv2_ip_set" "bad" {
  name       = "${var.name}-bad"
  scope      = "REGIONAL"
  depends_on = [aws_wafv2_ip_set.bad]
}

data "aws_wafv2_regex_pattern_set" "paths" {
  name       = "${var.name}-paths"
  scope      = "REGIONAL"
  depends_on = [aws_wafv2_regex_pattern_set.paths]
}

data "aws_wafv2_rule_group" "own" {
  name       = "${var.name}-own"
  scope      = "REGIONAL"
  depends_on = [aws_wafv2_rule_group.own]
}

data "aws_wafv2_managed_rule_group" "common" {
  name        = "AWSManagedRulesCommonRuleSet"
  vendor_name = "AWS"
  scope       = "REGIONAL"
}

output "found" { value = data.aws_wafv2_web_acl.main.arn == aws_wafv2_web_acl.main.arn }
output "common" { value = data.aws_wafv2_managed_rule_group.common.capacity }
output "capacity" { value = aws_wafv2_web_acl.main.capacity }
