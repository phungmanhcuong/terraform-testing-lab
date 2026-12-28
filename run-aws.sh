#!/bin/bash
# Real AWS: creates short-lived tftest- tables in us-east-1 and removes them. Usage: run-aws.sh good | all (faults 1 to 7) | more (faults 8 to 23)
. "$(dirname "$0")/lib.sh"; set -o pipefail
acc=$(aws sts get-caller-identity --query Account --output text) || exit 2
[ "$(printf %s "$acc" | openssl dgst -sha256 -r | cut -c1-8)" = "$(cat "$L/.expected-account")" ] || { echo "not the expected AWS account: stopped"; exit 2; }
"$L/check-clean.sh" || { echo "tables of an earlier run exist: stopped"; exit 1; }
P=tftest-$(openssl rand -hex 4)-; O=$L/results/aws-$1; mkdir -p "$O"; echo "$P" >"$O/prefix"; echo "this run: $P"
trap '"$L/check-clean.sh" "$P" | tee "$O/clean.txt"' EXIT; trap 'exit 130' INT TERM
prepare
real() { # real <label> [patch]
  local n=$1 s=$SECONDS rc r; copy "aws-$P$n" "$2"; cp -R "$L/aws/probe" "$L/aws/real.tftest.hcl" "$W/aws-$P$n/tests/"; cd "$W/aws-$P$n" || return
  "$T" test -no-color -junit-xml=report.xml -var "name=$P${n%%-*}" >out 2>&1; rc=$?; hide <out >"$O/$n.log"; hide <report.xml >"$O/$n.xml" 2>/dev/null
  r=pass; [ $rc = 0 ] || r="CAUGHT in $(grep -m1 -E '\.\.\. fail$' out | sed -E 's/.*"(.*)".*/\1/')"
  case $r in *tests/*) r="CAUGHT at clean-up";; esac; [ $rc = 0 ] || grep -q '\.\.\. fail$' out || r="CAUGHT before the first test"
  echo "$n,$r,$((SECONDS-s)) s" | tee "$O/$n.csv"
}
if [ "$1" = good ]; then real 0-good; exit; fi
if [ "$1" = more ]; then # four at a time
  for k in 0 1 2 3; do (for p in "$L"/faults/[0-9][0-9]-*.patch; do n=$(basename "$p" .patch); [ $((10#${n%%-*}%4)) = $k ] && real "$n" "$p"; done) & done; wait
  cat "$O"/[0-9][0-9]-*.csv >"$L/results/aws-more.csv"; exit; fi
[ "$1" = all ] || { echo "say good, all or more"; exit 2; }
# 8. deletion protection: the clean-up must fail and leave one table
protected() {
  copy "aws-${P}p"; cp "$L/aws/protected.tftest.hcl" "$W/aws-${P}p/tests/"; cd "$W/aws-${P}p" || return
  "$T" test -no-color -var "name=${P}protected" 2>&1 | hide >"$O/protected.log"
  { echo "after the clean-up, the table is: $(aws dynamodb describe-table --region us-east-1 --table-name "${P}protected" --query 'Table.[TableStatus,DeletionProtectionEnabled]' --output text 2>&1 | hide)"; } | tee "$O/protected.txt"
}
# fault 7, asked directly: does AWS refuse it too?
direct() { aws dynamodb create-table --region us-east-1 --table-name "${P}direct" --billing-mode PAY_PER_REQUEST --attribute-definitions AttributeName=pk,AttributeType=S --key-schema AttributeName=pk,KeyType=HASH \
  --global-secondary-indexes 'IndexName=status-index,KeySchema=[{AttributeName=status,KeyType=HASH}],Projection={ProjectionType=KEYS_ONLY}' 2>&1 | hide | tee "$O/direct.txt"; }
# which tables does a policy with this ARN open? The simulator only calculates.
policy() { local base=arn:aws:dynamodb:us-east-1:$acc:table a; for a in "$base/orders/index/*" "*"; do
  echo "policy resource: $a"; aws iam simulate-custom-policy --policy-input-list "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Action\":\"dynamodb:Query\",\"Resource\":\"$a\"}]}" \
  --action-names dynamodb:Query --resource-arns "$base/orders/index/status-index" "$base/orders" "$base/payments/index/status-index" "$base/payments" \
  --query 'EvaluationResults[].ResourceSpecificResults[].[EvalResourceName,EvalResourceDecision]' --output text; done 2>&1 | hide | tee "$O/policy.txt"; }
direct; policy
(protected; real 7-index-column-not-declared "$L/faults/7-index-column-not-declared.patch"; real 2-plain-table-gets-index "$L/faults/2-plain-table-gets-index.patch"; real 1-protection-off-by-default "$L/faults/1-protection-off-by-default.patch") &
(for i in 3 4 5 6; do p=$(ls "$L"/faults/$i-*.patch); real "$(basename "$p" .patch)" "$p"; done) &
wait
