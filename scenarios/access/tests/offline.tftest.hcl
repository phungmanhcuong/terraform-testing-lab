# The real AWS provider, with fake keys.
provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

variables {
  name          = "shop"
  account_id    = "111122223333"
  tool_role_arn = "arn:aws:iam::444455556666:role/tool"
  external_id   = "agreed-text"
  boundary_arn  = "arn:aws:iam::111122223333:policy/limit"
}

run "only_the_tool_with_the_agreed_text_may_use_the_role" {
  command = plan

  assert {
    condition     = jsondecode(data.aws_iam_policy_document.trust.json).Statement[0].Principal == { AWS = var.tool_role_arn }
    error_message = "Only the role of the tool may use this role."
  }

  assert {
    condition     = try(jsondecode(data.aws_iam_policy_document.trust.json).Statement[0].Condition.StringEquals["sts:ExternalId"], "") == var.external_id
    error_message = "The external ID must be checked."
  }
}

run "rights_are_exact" {
  command = plan

  assert {
    condition     = ({ for s in jsondecode(data.aws_iam_policy_document.rights.json).Statement : s.Sid => s })["Files"].Resource == "arn:aws:s3:::shop-files/*"
    error_message = "The files are at bucket/*, and only of this bucket."
  }

  assert {
    condition     = ({ for s in jsondecode(data.aws_iam_policy_document.rights.json).Statement : s.Sid => s })["GiveRoleToFunction"].Resource == "arn:aws:iam::111122223333:role/shop-function"
    error_message = "Passing any role gives the tool every right."
  }

  assert {
    condition     = alltrue([for s in jsondecode(data.aws_iam_policy_document.rights.json).Statement : !can(s.NotAction) && !contains(flatten([s.Action]), "*") && !contains(flatten([s.Resource]), "*")])
    error_message = "No statement may allow everything."
  }
}
