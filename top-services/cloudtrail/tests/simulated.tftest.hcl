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
  name               = "shop-trail"
  account_id         = "123456789012"
  region             = "eu-west-1"
  key_arn            = "arn:aws:kms:eu-west-1:123456789012:key/11111111-2222-3333-4444-555555555555"
  role_arn           = "arn:aws:iam::123456789012:role/trail"
  alert_topic_arn    = "arn:aws:sns:eu-west-1:123456789012:alerts"
  watched_bucket_arn = "arn:aws:s3:::shop-data"
}

run "created" {
  command = apply
}

run "five_things_happen" {
  command   = apply
  state_key = "five_things_happen"

  module {
    source = "./tests/probe"
  }

  variables {
    step = "watch"
    with = { trail = run.created.trail, log_group = run.created.log_group, topic = var.alert_topic_arn }
  }

  assert {
    condition     = output.found.trail == "on, all regions, files are checked"
    error_message = "The trail must run everywhere, and notice changed files."
  }

  assert {
    condition     = output.found.logged == "reading and writing, files of shop-data"
    error_message = "Reading, writing and file access must be logged."
  }

  assert {
    condition     = output.found.root_logs_in == "root-user"
    error_message = "The root user must raise the alert."
  }

  assert {
    condition     = output.found.trail_is_stopped == "log-stopped"
    error_message = "Stopping the log must raise the alert."
  }

  assert {
    condition     = output.found.access_is_denied == "access-denied"
    error_message = "A refused request must raise the alert."
  }

  assert {
    condition     = output.found.normal_work == "nothing"
    error_message = "Normal work must not wake anyone."
  }

  assert {
    condition     = output.found.aws_itself == "nothing"
    error_message = "Work of AWS itself must not wake anyone."
  }
}
