#!/bin/bash
# run-cases.sh fixed|reader : each case goes through mocked, offline, plan, apply and use, and stops at the first failure.
# Green only when every case stops where cases/cases.txt expects it, with the expected message.
set -u; R=$1; ROOT=$(cd "$(dirname "$0")/.." && pwd); W=$ROOT/work; O=$ROOT/results/$R; mkdir -p "$W" "$O"
: "${AWS_ACCOUNT_ID:?}" "${CI_PIPELINE_ID:?}"; export TF_PLUGIN_CACHE_DIR=$W/plugins; mkdir -p "$TF_PLUGIN_CACHE_DIR"
hide() { sed -E "s/$AWS_ACCOUNT_ID/<account>/g; s/ASIA[A-Z0-9]{16}/<key>/g"; }
(cd "$ROOT/module" && terraform init -input=false -no-color >/dev/null) || exit 2
one() {
  IFS='|' read -r c role ef er mf mr <<<"$1"; n=${c%%-*}; d=$W/$R-$n; check=false; [ "$R" = reader ] && check=true; [ "$n" = 7 ] && check=true
  want=$ef msg=$mf; [ "$R" = reader ] && want=$er msg=$mr
  if [ "${DRIFT:-}" = true ] && [ "$n" = 0 ]; then want=use msg=dynamodb:PutItem; [ "$R" = reader ] && want=plan msg="may not read and write the table"; fi
  rm -rf "$d"; cp -a "$ROOT/module" "$d"; [ "$n" = 6 ] && cp "$ROOT/cases/own-role.tf" "$d/"
  got=nothing; s=$SECONDS; : >"$O/$c.log"
  for layer in 1-mocked 2-offline 3-plan 4-apply; do
    (cd "$d" && terraform test -no-color -filter="tests/$layer.tftest.hcl" -var "name=tftest-ci-$CI_PIPELINE_ID-$R-$n" -var "lambda_role_arn=arn:aws:iam::$AWS_ACCOUNT_ID:$role" -var "check_role=$check") >"$d/out" 2>&1; rc=$?
    { echo "### $layer"; hide <"$d/out"; } >>"$O/$c.log"
    [ $rc = 0 ] || { got=${layer#*-}; grep -q '"item_is_written"\.\.\. fail' "$d/out" && got=use; break; }
  done
  v=as-expected; [ "$got" = "$want" ] || v=SURPRISE; [ -z "$msg" ] || tr '\n' ' ' <"$O/$c.log" | tr -s ' ' | grep -qF "$msg" || v=SURPRISE-MESSAGE
  grep -q "left the following resources" "$O/$c.log" && v=LEFTOVERS
  echo "$R|$c|$got|$want|$v|$((SECONDS-s))" >"$O/$c.row"
}
grep -vE '^#|^$' "$ROOT/cases/cases.txt" | grep -E "^[${CASES:-0-7}]-" >"$W/list-$R"
i=0; while read -r l; do one "$l" </dev/null & i=$((i+1)); [ $((i%4)) = 0 ] && wait; done <"$W/list-$R"; wait
{ echo "runner|case|stopped by|expected|verdict|seconds"; cat "$O"/*.row; } | tee "$O/table.txt"
bad=$(cat "$O"/*.row | grep -vc '|as-expected|')
{ echo "<testsuite name=\"$R runner\" tests=\"$(cat "$O"/*.row | wc -l)\" failures=\"$bad\">"
  while IFS='|' read -r r c got want v s; do echo "<testcase name=\"$c: stopped by $got\" classname=\"$r\" time=\"$s\">"; [ "$v" = as-expected ] || echo "<failure message=\"$v: expected $want\"/>"; echo "</testcase>"; done < <(cat "$O"/*.row); echo "</testsuite>"; } >"$O/report.xml"
[ "$bad" = 0 ] || { for f in $(grep -lv '|as-expected|' "$O"/*.row); do echo "=== ${f%.row}"; tail -40 "${f%.row}.log"; done; exit 1; }
