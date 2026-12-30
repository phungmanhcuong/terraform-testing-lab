# What exists before the role: the role of the tool, and the upper limit. AWS refuses a policy that names a role that does not exist.
variable "name" { type = string }

data "aws_caller_identity" "this" {}

resource "aws_iam_role" "tool" {
  name = "${var.name}-tool"

  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "ec2.amazonaws.com" } }]
  })
}

resource "aws_iam_policy" "limit" {
  name = "${var.name}-limit"

  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = ["s3:*", "lambda:*", "iam:PassRole"], Resource = "*" }]
  })
}

output "account_id" { value = data.aws_caller_identity.this.account_id }
output "tool_role_arn" { value = aws_iam_role.tool.arn }
output "boundary_arn" { value = aws_iam_policy.limit.arn }
