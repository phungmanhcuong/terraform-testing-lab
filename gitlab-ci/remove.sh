#!/bin/bash
# Run by an admin at the end: removes the six test roles and any tftest-ci- function, table or log group. Nothing else.
set -uo pipefail; export AWS_PAGER="" AWS_REGION=us-east-1; P=tftest-ci-
for f in $(aws lambda list-functions --query "Functions[?starts_with(FunctionName,'$P')].FunctionName" --output text); do aws lambda delete-function --function-name "$f" >/dev/null && echo "removed function $f"; done
for t in $(aws dynamodb list-tables --query "TableNames[?starts_with(@,'$P')]" --output text); do aws dynamodb delete-table --table-name "$t" >/dev/null && aws dynamodb wait table-not-exists --table-name "$t" && echo "removed table $t"; done
for g in $(aws logs describe-log-groups --log-group-name-prefix "/aws/lambda/$P" --query 'logGroups[].logGroupName' --output text); do aws logs delete-log-group --log-group-name "$g" && echo "removed log group $g"; done
for r in lambda-good lambda-wrong-trust lambda-no-write lambda-not-allowed runner-fixed runner-reader; do
  [ "$(aws iam list-role-tags --role-name $P$r --query 'Tags[?Key==`purpose`].Value' --output text 2>/dev/null)" = terraform-ci-testing-lab ] || { echo "$P$r: not there or not from this lab"; continue; }
  for p in $(aws iam list-role-policies --role-name $P$r --query PolicyNames --output text); do aws iam delete-role-policy --role-name $P$r --policy-name "$p"; done; aws iam delete-role --role-name $P$r && echo "removed role $P$r"; done
echo "left: roles $(aws iam list-roles --query "length(Roles[?starts_with(RoleName,'$P')])"), functions $(aws lambda list-functions --query "length(Functions[?starts_with(FunctionName,'$P')])"), tables $(aws dynamodb list-tables --query "length(TableNames[?starts_with(@,'$P')])"), log groups $(aws logs describe-log-groups --log-group-name-prefix "/aws/lambda/$P" --query 'length(logGroups)')"
