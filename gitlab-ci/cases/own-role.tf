# Case 6: the code tries to make its own role.
resource "aws_iam_role" "own" {
  name = "${var.name}-own"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "lambda.amazonaws.com" } }]
  })
}
