mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" } # a mock does not build the real policy: see offline.tftest.hcl
  }
}

variables {
  name          = "shop"
  account_id    = "111122223333"
  tool_role_arn = "arn:aws:iam::444455556666:role/tool"
  external_id   = "agreed-text"
  boundary_arn  = "arn:aws:iam::111122223333:policy/limit"
}

run "role_has_a_limit" {
  command = plan

  assert {
    condition     = aws_iam_role.this.permissions_boundary == var.boundary_arn
    error_message = "The role needs its upper limit."
  }

  assert {
    condition     = aws_iam_role.this.max_session_duration == 3600
    error_message = "A session must end after one hour."
  }
}
