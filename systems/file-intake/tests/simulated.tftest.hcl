# A simulated AWS on this computer (moto). run-systems.sh sets its address in AWS_ENDPOINT_URL.
provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "fake"
  secret_key                  = "fake"
  s3_use_path_style           = true
  skip_credentials_validation = true
  skip_metadata_api_check     = true
}

variables {
  name = "shop-files"
}

run "created" {
  command = apply
}

run "files_are_uploaded_and_worked_on" {
  command = apply

  module {
    source = "./tests/probe"
  }

  variables {
    step = "upload"
    with = run.created.worker_settings
  }

  assert {
    condition     = output.found.worked_on == "in/a.csv"
    error_message = "Exactly one file is work: in/a.csv."
  }

  assert {
    condition     = output.found.result == "3 lines"
    error_message = "The result file must be there."
  }

  assert {
    condition     = output.found.second_time == "nothing"
    error_message = "The result file started the worker again: an endless loop."
  }
}

run "the_same_message_twice_is_harmless" {
  command = apply

  module {
    source = "./tests/probe"
  }

  variables {
    step = "repeat"
    with = run.created.worker_settings
  }

  assert {
    condition     = output.found.worked_on == "nothing"
    error_message = "A file that is done must not be done again."
  }
}

run "a_deleted_file_is_no_work" {
  command = apply

  module {
    source = "./tests/probe"
  }

  variables {
    step = "delete"
    with = run.created.worker_settings
  }

  assert {
    condition     = output.found.messages == "0"
    error_message = "Deleting a file must not start the worker."
  }
}
