#!/bin/bash
# No AWS login and no cost: the modules in services/, good and with each fault: static checks, mocked tests, offline plan.
. "$(dirname "$0")/lib.sh"
export AWS_EC2_METADATA_DISABLED=true AWS_SHARED_CREDENTIALS_FILE=/dev/null AWS_CONFIG_FILE=/dev/null; unset AWS_PROFILE AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
O=$L/results/services; B=$W/services; mkdir -p "$O" "$B/base"; cp "$L/services/lambda/main.tf" "$B/base/" # this one uses both providers
(cd "$B/base" && "$T" init -input=false -no-color >/dev/null) || exit 2
"$L/bin/trivy" config -q --cache-dir "$W/trivy" "$B/base" >/dev/null 2>&1
one() { # one <service> <name> [patch]
  local s=$1 n=$2 d="$B/$1-$2" log="$O/$1/$2.log"; rm -rf "$d"; mkdir -p "$d" "$O/$s"; cp -R "$L/services/$s/main.tf" "$L/services/$s/tests" "$d/"
  ln -s "$B/base/.terraform" "$d/.terraform"; cp "$B/base/.terraform.lock.hcl" "$d/"; [ -z "$3" ] || patch -s "$d/main.tf" "$3" || exit 2
  cd "$d" || exit; : >"$log"; r() { "$@" >>"$log" 2>&1 && printf ',pass' || printf ',CAUGHT'; }
  { printf '%s,%s' "$s" "$n"; r bash -c "$T fmt -check main.tf && $T validate -no-color && NO_COLOR=1 $L/bin/tflint && $L/bin/trivy config -q --cache-dir $W/trivy --severity HIGH,CRITICAL --exit-code 1 main.tf"
    r "$T" test -no-color -filter=tests/logic.tftest.hcl; r env TF_LOG=DEBUG TF_LOG_PATH="$d/debug.log" "$T" test -no-color -filter=tests/offline.tftest.hcl; echo; } >"$O/$s/$n.csv"
}
i=0; for p in "$L"/services/*/tests "$L"/services/*/faults/*.patch; do
  case $p in */tests) one "$(basename "$(dirname "$p")")" 0-good & ;; *) one "$(basename "$(dirname "$(dirname "$p")")")" "$(basename "$p" .patch)" "$p" & ;; esac
  i=$((i+1)); [ $((i%6)) = 0 ] && wait; done; wait # six at a time
{ echo "service,module,static,mocked,offline_plan"; cat "$O"/*/*.csv; } | tee "$L/results/services.csv"
echo "requests to AWS in all offline plans: $(cat "$B"/*/debug.log | grep -c 'HTTP Request Sent')" | tee "$O/requests.txt"
