#!/bin/bash
# Which lock keeps the data when the key or the name of a table changes? Simulated AWS, no login, about 1 minute.
# Needs uv and the AWS CLI; the simulator (moto) is put into work/.
. "$(dirname "$0")/lib.sh"; MOTO=5.2.7; PORT=5690; B=$W/locks; O=$L/results/locks
export AWS_EC2_METADATA_DISABLED=true AWS_SHARED_CREDENTIALS_FILE=/dev/null AWS_CONFIG_FILE=/dev/null AWS_ACCESS_KEY_ID=fake AWS_SECRET_ACCESS_KEY=fake AWS_DEFAULT_REGION=eu-west-1 TF_PLUGIN_CACHE_DIR=$W/plugins AWS_ENDPOINT_URL=http://localhost:$PORT; unset AWS_PROFILE AWS_SESSION_TOKEN
rm -rf "$B" "$O"; mkdir -p "$B/base" "$O" "$W/plugins"; cp "$L/locks/main.tf" "$B/base/"
[ -x "$W/sim/bin/moto_server" ] || { uv venv -q "$W/sim" && uv pip install -q --python "$W/sim/bin/python" "moto[server]==$MOTO"; } || exit 2
(cd "$B/base" && "$T" init -input=false -no-color >init.txt 2>&1) || { cat "$B/base/init.txt"; exit 2; }
curl -s -o /dev/null "$AWS_ENDPOINT_URL" && { echo "port $PORT is in use"; exit 2; }
"$W/sim/bin/moto_server" -H localhost -p $PORT >"$B/sim.log" 2>&1 & sim=$!; trap 'kill $sim 2>/dev/null' EXIT
for _ in $(seq 60); do curl -s -o /dev/null "$AWS_ENDPOINT_URL/moto-api/" && break; sleep .5; done
order() { aws dynamodb get-item --table-name "$1" --key '{"pk":{"S":"order-1"}}' --query Item.pk.S --output text 2>/dev/null | grep -q '^order-1$'; }
one() { # one <lock> <change>
  local n=$1-$2 d=$B/$1-$2 l1="" l2="" plan=accepted apply=done data=LOST pid; mkdir -p "$d"; cp -R "$B/base/." "$d/"; cd "$d" || return
  case $1 in protection|both) l1='deletion_protection_enabled = true';; esac
  case $1 in prevent|both) l2='lifecycle { prevent_destroy = true }';; esac
  awk -v a="$l1" -v b="$l2" '/# lock/{print "  " a; print "  " b; next} {print}' "$B/base/main.tf" >main.tf; export TF_VAR_name=$n
  "$T" apply -auto-approve -input=false -no-color >version-1.txt 2>&1 && aws dynamodb put-item --table-name "$n" --item '{"pk":{"S":"order-1"}}' && order "$n" || { echo "$1,$2,SETUP FAILED,,"; return; }
  case $2 in key) sed 's/"pk"/"order_id"/' main.tf >new.tf;; name) sed 's/"aws_dynamodb_table" "table"/"aws_dynamodb_table" "orders"/' main.tf >new.tf;; esac; mv new.tf main.tf
  "$T" plan -input=false -no-color >plan.txt 2>&1 || plan=refused
  "$T" apply -auto-approve -input=false -no-color >apply.txt 2>&1 & pid=$!
  for _ in $(seq 25); do kill -0 $pid 2>/dev/null || break; sleep 1; done
  if kill -0 $pid 2>/dev/null; then kill -9 $pid; wait $pid 2>/dev/null; apply=stuck; else wait $pid || apply=refused; fi
  order "$n" && data=kept; echo "$1,$2,$plan,$apply,$data"
  { echo "== plan"; cat plan.txt; echo "== apply"; cat apply.txt; } | sed -E 's/RequestID: [A-Za-z0-9-]+/RequestID: .../g' | hide >"$O/$n.txt"
}
for l in none protection prevent both; do for c in key name; do one $l $c >"$B/$l-$c.csv" 2>/dev/null & jobs="$jobs $!"; done; done; wait $jobs
{ echo "lock,change,plan,apply,order"; for l in none protection prevent both; do cat "$B/$l-key.csv" "$B/$l-name.csv"; done; } | tee "$L/results/locks.csv"
