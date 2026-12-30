# A simulated AWS on this computer (moto). run-top-services.sh sets its address in AWS_ENDPOINT_URL.
provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  s3_use_path_style           = true
  skip_credentials_validation = true
  skip_metadata_api_check     = true
}

variables {
  name = "shop-data"
}

run "around" {
  command   = apply
  state_key = "around"

  module {
    source = "./tests/around"
  }
}

run "before" {
  command   = apply
  state_key = "shop"

  module {
    source = "./tests/version-1"
  }

  variables {
    account_id     = run.around.account_id
    admin_role_arn = run.around.me
    user_role_arns = [run.around.me]
  }
}

run "data_is_encrypted" {
  command   = apply
  state_key = "data_is_encrypted"

  module {
    source = "./tests/probe"
  }

  variables {
    step = "write"
    with = { alias = run.before.alias, bucket = run.before.bucket, key = run.before.key_arn }
  }

  assert {
    condition     = output.found.ok == "yes"
    error_message = "Data and a file must be encrypted."
  }
}

run "changed" {
  command   = apply
  state_key = "shop"

  variables {
    account_id     = run.around.account_id
    admin_role_arn = run.around.me
    user_role_arns = [run.around.me]
  }
}

run "data_is_read_again" {
  command   = apply
  state_key = "data_is_read_again"

  module {
    source = "./tests/probe"
  }

  variables {
    step = "read"
    with = { alias = run.before.alias, bucket = run.before.bucket, key = run.before.key_arn }
  }

  assert {
    condition     = output.found.text == "secret"
    error_message = "The data from before the change must stay readable."
  }

  assert {
    condition     = output.found.file == "secret"
    error_message = "The file from before the change must stay readable."
  }

  assert {
    condition     = output.found.other_app == "refused"
    error_message = "Data must not open with the name of another app."
  }
}

run "the_key_is_healthy" {
  command   = apply
  state_key = "the_key_is_healthy"

  module {
    source = "./tests/probe"
  }

  variables {
    step = "check"
    with = { alias = run.changed.alias, bucket = run.changed.bucket, key = run.changed.key_arn }
  }

  assert {
    condition     = output.found.state == "Enabled, encrypts"
    error_message = "The key must be on, and made for encryption."
  }

  assert {
    condition     = output.found.renewed == "every 365 days"
    error_message = "The key must be renewed every year."
  }

  assert {
    condition     = output.found.new_file == "our key"
    error_message = "New files must use our own key."
  }
}
