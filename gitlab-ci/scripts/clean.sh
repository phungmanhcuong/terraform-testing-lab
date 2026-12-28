#!/bin/bash
# Deletes what a broken-off job of this pipeline may have left. It knows the names, so the role needs no right to list.
export AWS_PAGER="" AWS_REGION=us-east-1; left=0
for r in fixed reader; do for n in 0 1 2 3 4 5 6 7 limits; do x=tftest-ci-$CI_PIPELINE_ID-$r-$n
  for c in "lambda delete-function --function-name $x" "dynamodb delete-table --table-name $x" "logs delete-log-group --log-group-name /aws/lambda/$x"; do
    # shellcheck disable=SC2086
    out=$(aws $c 2>&1) && { echo "removed left-over: $c"; left=1; continue; }; echo "$out" | grep -q ResourceNotFound || { echo "$c: $out" | sed "s/$AWS_ACCOUNT_ID/<account>/g"; exit 1; }
  done; done; done; [ $left = 1 ] || echo "nothing was left"
