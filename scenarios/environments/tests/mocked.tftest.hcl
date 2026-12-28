mock_provider "aws" {}

variables {
  name        = "shop"
  environment = "production"
}

run "production_is_safe" {
  command = plan

  assert {
    condition     = aws_db_instance.this.multi_az && aws_db_instance.this.backup_retention_period == 14 && aws_db_instance.this.instance_class == "db.m7g.large"
    error_message = "Production needs a standby, 14 days of backups and the large size."
  }

  assert {
    condition     = aws_db_instance.this.deletion_protection && !aws_db_instance.this.skip_final_snapshot
    error_message = "Production must not be deleted by mistake."
  }
}

run "development_is_cheap" {
  command = plan

  variables {
    environment = "development"
  }

  assert {
    condition     = !aws_db_instance.this.multi_az && aws_db_instance.this.instance_class == "db.t4g.micro"
    error_message = "Development must use the small size, without a standby."
  }
}

run "one_change_keeps_the_other_defaults" {
  command = plan

  variables {
    settings = { size = "db.m7g.xlarge" }
  }

  assert {
    condition     = aws_db_instance.this.instance_class == "db.m7g.xlarge"
    error_message = "The change must win over the default."
  }

  assert {
    condition     = aws_db_instance.this.multi_az && aws_db_instance.this.backup_retention_period == 14
    error_message = "The other defaults must stay."
  }
}

run "password_is_not_in_the_state" {
  command = plan

  assert {
    condition     = aws_db_instance.this.manage_master_user_password == true && aws_db_instance.this.password == null
    error_message = "AWS must make and keep the password."
  }
}

run "production_without_backups_is_refused" {
  command = plan

  variables {
    settings = { backup_days = 0 }
  }

  expect_failures = [var.settings]
}

run "development_without_backups_is_accepted" {
  command = plan

  variables {
    environment = "development"
    settings    = { backup_days = 0 }
  }
}

run "unknown_environment_is_refused" {
  command = plan

  variables {
    environment = "prod"
  }

  expect_failures = [var.environment]
}
