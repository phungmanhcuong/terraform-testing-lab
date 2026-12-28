#!/bin/bash
# limits.sh fixed|reader : what the pipeline role must not be able to do. Green only when AWS refuses each one.
R=$1; bad=0; B=arn:aws:iam::$AWS_ACCOUNT_ID:role; export AWS_PAGER="" AWS_REGION=us-east-1; mkdir -p results; O=results/limits-$R.txt; : >"$O"
try() { # try refused|allowed "what" command...
  want=$1 what=$2; shift 2; out=$("$@" 2>&1); rc=$?; got=allowed; [ $rc = 0 ] || got=error; echo "$out" | grep -qE 'AccessDenied|not authorized' && got=refused
  ok=ok; [ "$got" = "$want" ] || { ok=SURPRISE; bad=1; echo "$out" | sed "s/$AWS_ACCOUNT_ID/<account>/g" | head -5; }; echo "$R|$what|$got|$ok" | tee -a "$O"; }
trust='{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"lambda.amazonaws.com"},"Action":"sts:AssumeRole"}]}'
all='{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":"*","Resource":"*"}]}'
n=tftest-ci-$CI_PIPELINE_ID-$R-limits; printf 'def handler(e, c): return 1\n' >/tmp/handler.py; (cd /tmp && rm -f f.zip && python3 -c "import zipfile;zipfile.ZipFile('f.zip','w').write('handler.py')")
try refused "create a role" aws iam create-role --role-name "$n" --assume-role-policy-document "$trust"
try refused "give itself more rights" aws iam put-role-policy --role-name "tftest-ci-runner-$R" --policy-name more --policy-document "$all"
try refused "change a hand-made role" aws iam put-role-policy --role-name tftest-ci-lambda-good --policy-name more --policy-document "$all"
try refused "change who may use a role" aws iam update-assume-role-policy --role-name tftest-ci-lambda-good --policy-document "$trust"
try refused "pass a role that is not on its list" aws lambda create-function --function-name "$n" --runtime python3.13 --handler handler.handler --role "$B/tftest-ci-lambda-not-allowed" --zip-file fileb:///tmp/f.zip
try refused "become a hand-made role" aws sts assume-role --role-arn "$B/tftest-ci-lambda-good" --role-session-name limits-test
try refused "create a table with another name" aws dynamodb create-table --table-name "outside-$n" --billing-mode PAY_PER_REQUEST --attribute-definitions AttributeName=pk,AttributeType=S --key-schema AttributeName=pk,KeyType=HASH
try refused "list all roles" aws iam list-roles
w=refused; [ "$R" = reader ] && w=allowed
try $w "read a hand-made role" aws iam get-role --role-name tftest-ci-lambda-good
exit $bad
