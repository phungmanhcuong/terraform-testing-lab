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
  name     = "shop-api"
  role_arn = "arn:aws:iam::111122223333:role/shop-api"
}

run "role" {
  command   = apply
  state_key = "role"

  module {
    source = "./tests/role"
  }
}

run "first_release" {
  command   = apply
  state_key = "shop"

  variables {
    release = "one"
  }
}

run "first_release_seen_by_callers" {
  command   = apply
  state_key = "first_release"

  module {
    source = "./tests/probe"
  }

  variables {
    step = "look"
    with = { name = "shop-api", newest = run.first_release.newest }
  }

  assert {
    condition     = output.found.live == "100% one"
    error_message = "Everyone must get release one."
  }
}

run "try_out" {
  command   = apply
  state_key = "shop"

  variables {
    release        = "two"
    stable_version = "1"
    try_percent    = 10
  }
}

run "try_out_seen_by_callers" {
  command   = apply
  state_key = "try_out"

  module {
    source = "./tests/probe"
  }

  variables {
    step = "look"
    with = { name = "shop-api", newest = run.try_out.newest }
  }

  assert {
    condition     = output.found.live == "90% one, 10% two"
    error_message = "Only 10 percent may get release two."
  }
}

run "all_get_it" {
  command   = apply
  state_key = "shop"

  variables {
    release = "two"
  }
}

run "all_get_it_seen_by_callers" {
  command   = apply
  state_key = "all_get_it"

  module {
    source = "./tests/probe"
  }

  variables {
    step = "look"
    with = { name = "shop-api", newest = run.all_get_it.newest }
  }

  assert {
    condition     = output.found.live == "100% two"
    error_message = "Everyone must get release two."
  }
}

run "back_again" {
  command   = apply
  state_key = "shop"

  variables {
    release        = "two"
    stable_version = "1"
  }
}

run "back_again_seen_by_callers" {
  command   = apply
  state_key = "back_again"

  module {
    source = "./tests/probe"
  }

  variables {
    step = "look"
    with = { name = "shop-api", newest = run.back_again.newest }
  }

  assert {
    condition     = output.found.live == "100% one"
    error_message = "After going back, everyone must get release one."
  }
}
