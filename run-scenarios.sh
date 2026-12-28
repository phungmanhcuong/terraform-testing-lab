#!/bin/bash
# No AWS login and no cost: the scenarios, good and with each fault: static checks, mocked tests, offline plan, simulated AWS.
# Usage: run-scenarios.sh [good | <scenario>]. Needs uv and the AWS CLI; the simulator (moto) is put into work/.
. "$(dirname "$0")/lib.sh"; SET=${SET:-scenarios}; MOTO=5.2.7; O=$L/results/$SET; B=$W/$SET; mkdir -p "$O" "$B" "$W/plugins"
export AWS_EC2_METADATA_DISABLED=true AWS_SHARED_CREDENTIALS_FILE=/dev/null AWS_CONFIG_FILE=/dev/null AWS_ACCESS_KEY_ID=fake AWS_SECRET_ACCESS_KEY=fake AWS_DEFAULT_REGION=eu-west-1 PATH=$W/sim/bin:$PATH TF_PLUGIN_CACHE_DIR=$W/plugins; unset AWS_PROFILE AWS_SESSION_TOKEN AWS_ENDPOINT_URL
[ -x "$W/sim/bin/moto_server" ] || { uv venv -q "$W/sim" && uv pip install -q --python "$W/sim/bin/python" "moto[server]==$MOTO"; } || exit 2
for s in "$L/$SET"/*/; do s=$(basename "$s"); rm -rf "$B/base-$s"; cp -R "$L/$SET/$s" "$B/base-$s"; (cd "$B/base-$s" && "$T" init -input=false -no-color >"$B/init-$s.txt" 2>&1) || { cat "$B/init-$s.txt"; exit 2; }; done
"$L/bin/trivy" config -q --cache-dir "$W/trivy" "$B/base-$s/main.tf" >/dev/null 2>&1
simulated() { # stops when the clean-up starts: it can take minutes, and the whole simulator is thrown away
  local out=$d/simulated.txt pid end=$((SECONDS+${LIMIT:-240})); AWS_ENDPOINT_URL=http://localhost:$1 "$T" test -no-color -filter=tests/simulated.tftest.hcl >"$out" 2>&1 & pid=$!
  while kill -0 $pid 2>/dev/null && ! grep -q 'tearing down' "$out" && [ $SECONDS -lt $end ]; do sleep .3; done
  if ! grep -q 'tearing down' "$out"; then printf ',STUCK'; elif grep -qE '"\.\.\. fail' "$out"; then printf ',CAUGHT'; else printf ',pass'; fi
  { pkill -9 -P $pid; kill -9 $pid; wait $pid; } 2>/dev/null; cat "$out" >>"$log"
}
one() { # one <port> <scenario> <name> [patch]: each has its own simulator
  local s=$2 n=$3 d="$B/$2-$3" log="$O/$2/$3.log" sim; export AWS_REGION=eu-west-1; rm -rf "$d"; mkdir -p "$d" "$O/$s"; cp -R "$L/$SET/$s/main.tf" "$L/$SET/$s/tests" "$d/"
  ln -s "$B/base-$s/.terraform" "$d/.terraform"; cp "$B/base-$s/.terraform.lock.hcl" "$d/"; [ -z "$4" ] || patch -s "$d/main.tf" "$4" || exit 2
  cd "$d" || exit; : >"$log"; r() { "$@" >>"$log" 2>&1 && printf ',pass' || printf ',CAUGHT'; }
  "$W/sim/bin/moto_server" -H localhost -p "$1" >"$d/sim.log" 2>&1 & sim=$!; 
  for _ in $(seq 60); do curl -s -o /dev/null "http://localhost:$1/moto-api/" && break; sleep .5; done
  { printf '%s,%s' "$s" "$n"; r bash -c "$T fmt -check main.tf && $T validate -no-color && NO_COLOR=1 $L/bin/tflint && $L/bin/trivy config -q --cache-dir $W/trivy --severity HIGH,CRITICAL --exit-code 1 main.tf"
    r "$T" test -no-color -filter=tests/mocked.tftest.hcl; if [ -e tests/offline.tftest.hcl ]; then r "$T" test -no-color -filter=tests/offline.tftest.hcl; else printf ',-'; fi
    if [ -e tests/simulated.tftest.hcl ]; then simulated "$1"; else printf ',-'; fi; echo; } >"$O/$s/$n.csv"
  { kill $sim; wait $sim; } 2>/dev/null
  sed "s#$L#.#g; s#$HOME#~#g" "$log" >"$log.tmp" && mv "$log.tmp" "$log" # no private paths in the results
}
jobs=(); for s in "$L/$SET"/*/; do s=$(basename "$s"); case $1 in ""|good|"$s") ;; *) continue;; esac; jobs+=("$s 0-good"); [ "$1" = good ] || for p in "$L/$SET/$s"/faults/*.patch; do jobs+=("$s $(basename "$p" .patch) $p"); done; done
N=${LANES:-8}; for ((lane=0; lane<N; lane++)); do (for ((i=lane; i<${#jobs[@]}; i+=N)); do read -r s n p <<<"${jobs[$i]}"; one $((5700+i)) "$s" "$n" "$p"; done) & done; wait # N at a time; most of the time is waiting
{ echo "scenario,module,static,mocked,offline_plan,simulated_aws"; cat "$O"/*/*.csv; } | tee "$L/results/$SET.csv"
