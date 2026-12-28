#!/bin/bash
# No AWS login and no cost: static checks, two sets of mocked tests and the offline plan, for the good module and each fault.
. "$(dirname "$0")/lib.sh"; prepare
export AWS_EC2_METADATA_DISABLED=true AWS_SHARED_CREDENTIALS_FILE=/dev/null AWS_CONFIG_FILE=/dev/null; unset AWS_PROFILE AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
O=$L/results/offline; mkdir -p "$O"
one() {
  copy "off-$1" "$2"; cp "$L"/module/tests/*.hcl "$W/off-$1/tests/"; cd "$W/off-$1" || exit; : >"$O/$1.log"
  r() { "$@" >>"$O/$n.log" 2>&1 && printf 'pass,' || printf 'CAUGHT,'; }; n=$1
  { printf '%s,' "$1"; r bash -c "$T fmt -check main.tf && $T validate && $L/bin/tflint && $L/bin/trivy config -q --cache-dir $W/trivy --severity HIGH,CRITICAL --exit-code 1 main.tf"
    r "$T" test -no-color -filter=tests/table.tftest.hcl; r "$T" test -no-color -filter=tests/more.tftest.hcl; r "$T" test -no-color -filter=tests/provider.tftest.hcl; echo; } >"$O/$1.csv"
}
"$L/bin/trivy" config -q --cache-dir "$W/trivy" "$L/module" >/dev/null 2>&1
one 0-good; for p in "$L"/faults/*.patch; do one "$(basename "$p" .patch)" "$p" & i=$((i+1)); [ $((i%6)) = 0 ] && wait; done; wait # six at a time
{ echo "module,static,mocked,mocked_more,offline_plan,"; cat "$O"/[0-9]-*.csv "$O"/[0-9][0-9]-*.csv; } | tee "$L/results/offline.csv"
# the weak test must (wrongly) pass with fault 1
copy weak "$L/faults/1-protection-off-by-default.patch"; cp "$L/faults/weak-test.tftest.hcl" "$W/weak/tests/"; cd "$W/weak"; echo "weak test with fault 1: $("$T" test -no-color | tail -1)" | tee "$O/weak.txt"
# does anything go to AWS? the debug log lists each request; the data source is the control that must show some
cd "$W/off-0-good"; for f in table provider; do TF_LOG=DEBUG TF_LOG_PATH=$O/debug-$f.log "$T" test -no-color -filter=tests/$f.tftest.hcl >/dev/null; done
copy ds; rm "$W/ds/main.tf"; cp "$L/aws/datasource/main.tf" "$W/ds/"; cp "$L/aws/datasource/fake.tftest.hcl" "$W/ds/tests/"; cd "$W/ds"; TF_LOG=DEBUG TF_LOG_PATH=$O/debug-datasource.log "$T" test -no-color >"$O/datasource.txt" 2>&1; echo "exit $?" >>"$O/datasource.txt"
for f in table provider datasource; do echo "$f: $(grep -c 'HTTP Request Sent' "$O/debug-$f.log") AWS requests"; done | tee "$O/requests.txt"
# the offline plan for both option values
for p in "" "$L"/faults/[27]-*.patch; do copy both "$p"; cp "$L/faults/plan-both-options.tftest.hcl" "$W/both/tests/"; echo "plan both options, $(basename "${p:-good}" .patch): $(cd "$W/both" && "$T" test -no-color | tail -1)"; done | tee "$O/both.txt"
