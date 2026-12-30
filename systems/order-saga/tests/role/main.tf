# Role of the workflow
variable "name" { type = string }

resource "aws_iam_role" "this" {
  name = "${var.name}-workflow"

  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "states.amazonaws.com" } }]
  })
}

resource "aws_iam_role_policy" "this" {
  name = "tables"
  role = aws_iam_role.this.id

  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = ["dynamodb:PutItem", "dynamodb:UpdateItem"], Resource = "arn:aws:dynamodb:*:*:table/${var.name}-*" }]
  })
}

output "arn" {
  value      = aws_iam_role.this.arn
  depends_on = [aws_iam_role_policy.this]
}
