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
  name    = "shop"
  profile = "shop-server"
}

run "around" {
  command   = apply
  state_key = "around"

  module {
    source = "./tests/around"
  }
}

run "first_release" {
  command   = apply
  state_key = "shop"

  variables {
    release = "one"
    network = run.around.network
    image   = run.around.image
  }
}

run "servers_are_inspected" {
  command   = apply
  state_key = "servers_are_inspected"

  module {
    source = "./tests/probe"
  }

  variables {
    step = "look"
    with = { group = run.first_release.group, balancer = run.around.network.balancer_group_id }
  }

  assert {
    condition     = output.found.servers == "2 in 2 zones"
    error_message = "Two servers in two zones must run."
  }

  assert {
    condition     = output.found.release == "one"
    error_message = "Every server must start release one."
  }

  assert {
    condition     = output.found.metadata == "token needed"
    error_message = "The metadata of a server must need a token."
  }

  assert {
    condition     = output.found.disks == "encrypted, deleted with the server"
    error_message = "Disks must be encrypted, and go away with the server."
  }

  assert {
    condition     = output.found.way_in == "8080 from the balancer"
    error_message = "The only way in is from the load balancer, to the port of the app."
  }
}

run "one_server_dies" {
  command   = apply
  state_key = "one_server_dies"

  module {
    source = "./tests/probe"
  }

  variables {
    step = "kill"
    with = { group = run.first_release.group, balancer = run.around.network.balancer_group_id }
  }

  assert {
    condition     = output.found.servers == "2 in 2 zones"
    error_message = "The group must replace the server."
  }
}

run "the_group_grew" {
  command   = apply
  state_key = "the_group_grew"

  module {
    source = "./tests/probe"
  }

  variables {
    step = "grow"
    with = { group = run.first_release.group, balancer = run.around.network.balancer_group_id }
  }

  assert {
    condition     = output.found.servers == "4 in 2 zones"
    error_message = "The group must be able to grow to 4."
  }
}

# The same code again. A new release is not possible here: the simulator cannot replace servers one after the other.
run "applied_again" {
  command   = apply
  state_key = "shop"

  variables {
    release = "one"
    network = run.around.network
    image   = run.around.image
  }
}

run "nothing_was_reset" {
  command   = apply
  state_key = "nothing_was_reset"

  module {
    source = "./tests/probe"
  }

  variables {
    step = "look"
    with = { group = run.first_release.group, balancer = run.around.network.balancer_group_id }
  }

  assert {
    condition     = output.found.servers == "4 in 2 zones"
    error_message = "Applying again must not stop the extra servers."
  }
}
