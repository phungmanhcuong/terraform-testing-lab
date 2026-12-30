# Who works with the key. AWS refuses a key policy that names someone who does not exist, or that locks out the one who sends it.
# So the login of this test manages the key, and also uses it.
data "aws_caller_identity" "this" {}

output "account_id" { value = data.aws_caller_identity.this.account_id }
output "me" { value = data.aws_caller_identity.this.arn }
