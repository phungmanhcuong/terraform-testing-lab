#!/bin/bash
# check-clean.sh [prefix]: lists tftest- tables. With the prefix of one run it deletes the tables of that run, and no others.
. "$(dirname "$0")/lib.sh"
list() { aws dynamodb list-tables --region us-east-1 --query 'TableNames[]' --output text | tr '\t' '\n' | grep "^${1:-tftest-}"; }
case "$1" in ""|tftest-????????-) ;; *) echo "prefix must look like tftest-1a2b3c4d-"; exit 2;; esac
if [ -n "$1" ]; then for t in $(list "$1"); do echo "deleting left-over $t"
  aws dynamodb update-table --region us-east-1 --table-name "$t" --no-deletion-protection-enabled >/dev/null 2>&1; aws dynamodb wait table-exists --region us-east-1 --table-name "$t"
  aws dynamodb delete-table --region us-east-1 --table-name "$t" >/dev/null && aws dynamodb wait table-not-exists --region us-east-1 --table-name "$t"; done; fi
aws dynamodb list-tables --region us-east-1 >/dev/null || { echo "cannot read AWS"; exit 2; }
n=$(list | wc -l | tr -d ' '); echo "tftest- tables in AWS now: $n"; [ "$n" = 0 ]
