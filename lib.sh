L=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); T=$L/bin/terraform; W=$L/work
export TF_IN_AUTOMATION=1 CHECKPOINT_DISABLE=1 AWS_PAGER=""
hide() { sed -E 's/[0-9]{12}/<account>/g'; }
prepare() { # one downloaded provider set, linked into each test folder
  mkdir -p "$W/base/tests"; cp "$L/module/main.tf" "$W/base/"; cp -R "$L/aws/probe" "$W/base/tests/"; cp "$L/aws/real.tftest.hcl" "$W/base/tests/"
  (cd "$W/base" && "$T" init -input=false -no-color -var name=init-only >/dev/null) || exit 2
}
copy() { # copy <folder> [patch]
  rm -rf "${W:?}/$1"; mkdir -p "$W/$1/tests"; ln -s "$W/base/.terraform" "$W/$1/.terraform"; cp "$W/base/.terraform.lock.hcl" "$W/$1/"; cp "$L/module/main.tf" "$W/$1/"
  [ -z "$2" ] || patch -s "$W/$1/main.tf" "$2"
}
simulator() { # moto and what the corrections and comparisons need, once, in work/sim
  [ -e "$W/sim/ready-1" ] || { { [ -x "$W/sim/bin/python" ] || uv venv -q --python 3.10 "$W/sim"; } && uv pip install -q --python "$W/sim/bin/python" "moto[server]==5.2.7" boto3==1.45.8 cbor2==6.3.0 pytest pytest-xdist && touch "$W/sim/ready-1"; }
}
