mock_provider "aws" {
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:eu-west-1:111122223333:key/11111111-2222-3333-4444-555555555555" }
  }
}

variables {
  name           = "shop-data"
  account_id     = "111122223333"
  admin_role_arn = "arn:aws:iam::111122223333:role/key-admin"
  user_role_arns = ["arn:aws:iam::111122223333:role/shop"]
}

run "the_key_lives_long_and_is_renewed" {
  command = apply

  assert {
    condition     = aws_kms_key.this.enable_key_rotation && aws_kms_key.this.rotation_period_in_days <= 365
    error_message = "The key must be renewed every year."
  }

  assert {
    condition     = aws_kms_key.this.deletion_window_in_days == 30
    error_message = "A deleted key makes all data unreadable: use the longest waiting time."
  }
}

run "everyone_has_only_the_own_rights" {
  command = apply

  assert {
    condition     = alltrue([for s in jsondecode(aws_kms_key.this.policy).Statement : s.Principal != "*" && try(s.Principal.AWS, "") != "*"])
    error_message = "Nobody unknown may use the key."
  }

  assert {
    condition     = length([for a in one([for s in jsondecode(aws_kms_key.this.policy).Statement : s.Action if s.Sid == "Admins"]) : a if can(regex("^kms:(\\*|Decrypt|Encrypt|ReEncrypt|Generate)", a))]) == 0
    error_message = "People who manage the key must not read data."
  }

  assert {
    condition     = toset(one([for s in jsondecode(aws_kms_key.this.policy).Statement : s.Action if s.Sid == "Users"])) == toset(["kms:Encrypt", "kms:Decrypt", "kms:GenerateDataKey*"])
    error_message = "Programs need exactly these rights. Without data keys, S3 cannot store a file."
  }

  assert {
    condition     = one([for s in jsondecode(aws_kms_key.this.policy).Statement : try(s.Condition.StringEquals["kms:EncryptionContext:app"], "") if s.Sid == "Users"]) == "shop-data"
    error_message = "The key must only work for data of this app."
  }

  assert {
    condition     = one([for s in jsondecode(aws_kms_key.this.policy).Statement : try(s.Condition.Bool["kms:GrantIsForAWSResource"], "") if s.Sid == "Services"]) == "true"
    error_message = "Rights may be passed on to AWS services only."
  }
}

run "every_right_can_be_used" {
  command = apply

  assert {
    condition     = length([for s in jsondecode(aws_kms_key.this.policy).Statement : s if contains(s.Action, "kms:DescribeKey") && !can(s.Condition)]) == 1
    error_message = "DescribeKey does not know the app: with this condition it is never allowed."
  }
}

run "nobody_is_locked_out" {
  command = apply

  assert {
    condition     = length([for s in jsondecode(aws_kms_key.this.policy).Statement : s if s.Principal.AWS == "arn:aws:iam::111122223333:root" && contains(s.Action, "kms:PutKeyPolicy")]) == 1
    error_message = "Without the account in the policy, a deleted admin role locks everyone out."
  }
}

run "files_use_our_key" {
  command = apply

  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.this.rule).apply_server_side_encryption_by_default).kms_master_key_id == aws_kms_key.this.arn
    error_message = "The bucket must use our own key."
  }

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.this.rule).bucket_key_enabled
    error_message = "Without a bucket key, every file costs a request to KMS."
  }
}
