#!/bin/bash
# Run by an admin, before the pipeline: makes the six test roles "by hand" (without Terraform).
# Usage: bootstrap.sh <GitLab project path> <GitLab project id>
set -euo pipefail; cd "$(dirname "$0")"; export AWS_PAGER="" AWS_REGION=us-east-1
PROJECT_PATH=$1 PROJECT_ID=$2; A=$(aws sts get-caller-identity --query Account --output text); R=us-east-1; W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
old=$(aws iam list-roles --query 'Roles[?starts_with(RoleName,`tftest-ci-`)].RoleName' --output text); [ -z "$old" ] || { echo "already there: $old - run remove.sh first"; exit 1; }
aws iam get-open-id-connect-provider --open-id-connect-provider-arn "arn:aws:iam::$A:oidc-provider/gitlab.com" --query ClientIDList --output text | grep -qw https://gitlab.com
python3 - "$W" "$A" "$R" "$PROJECT_PATH" "$PROJECT_ID" <<'P'
import json,sys
w,a,r,path,pid=sys.argv[1:]
S=lambda act,res,**k:dict(Effect='Allow',Action=act,Resource=res,**k)
def out(n,*st): json.dump({'Version':'2012-10-17','Statement':list(st)},open(f'{w}/{n}.json','w'))
role=f'arn:aws:iam::{a}:role/tftest-ci-lambda'; table=f'arn:aws:dynamodb:{r}:{a}:table/tftest-ci-*'; fn=f'arn:aws:lambda:{r}:{a}:function:tftest-ci-*'; lg=f'arn:aws:logs:{r}:{a}:log-group:/aws/lambda/tftest-ci-*'
trust=lambda s:dict(Effect='Allow',Principal={'Service':s},Action='sts:AssumeRole')
out('trust-lambda',trust('lambda.amazonaws.com')); out('trust-ec2',trust('ec2.amazonaws.com'))
g='gitlab.com:'
out('trust-runner',dict(Effect='Allow',Principal={'Federated':f'arn:aws:iam::{a}:oidc-provider/gitlab.com'},Action='sts:AssumeRoleWithWebIdentity',Condition={'StringEquals':{g+'aud':'https://gitlab.com',g+'sub':f'project_path:{path}:ref_type:branch:ref:main',g+'project_id':pid,g+'ref_protected':'true',g+'runner_environment':'gitlab-hosted'}}))
logs=S(['logs:CreateLogStream','logs:PutLogEvents'],lg+':*')
out('lambda-write',S(['dynamodb:PutItem','dynamodb:GetItem'],table),logs); out('lambda-no-write',logs)
fixed=[S(['dynamodb:CreateTable','dynamodb:DescribeTable','dynamodb:DescribeContinuousBackups','dynamodb:DescribeTimeToLive','dynamodb:ListTagsOfResource','dynamodb:TagResource','dynamodb:DeleteTable'],table),
 S(['lambda:CreateFunction','lambda:GetFunction','lambda:GetFunctionConfiguration','lambda:GetFunctionCodeSigningConfig','lambda:ListVersionsByFunction','lambda:ListTags','lambda:TagResource','lambda:InvokeFunction','lambda:DeleteFunction'],fn),
 S(['logs:CreateLogGroup','logs:PutRetentionPolicy','logs:ListTagsForResource','logs:TagResource','logs:DeleteLogGroup'],[lg,lg+':*']), S('logs:DescribeLogGroups','*'),
 S('iam:PassRole',[role+x for x in('-good','-wrong-trust','-no-write')],Condition={'StringEquals':{'iam:PassedToService':'lambda.amazonaws.com'}})]
out('runner-fixed',*fixed); out('runner-reader',*fixed,S(['iam:GetRole','iam:SimulatePrincipalPolicy'],role+'-*'))
P
for f in trust-lambda trust-ec2 trust-runner lambda-write lambda-no-write runner-fixed runner-reader; do t="IDENTITY_POLICY"; x=(); case $f in trust-*) t=RESOURCE_POLICY; x=(--validate-policy-resource-type AWS::IAM::AssumeRolePolicyDocument);; esac
  v=$(aws accessanalyzer validate-policy --policy-type $t ${x[@]+"${x[@]}"} --policy-document "file://$W/$f.json" --query 'findings[].[findingType,issueCode]' --output text); echo "Access Analyzer, $f: ${v:-no findings}"; case "$v" in *ERROR*|*SECURITY_WARNING*) exit 1;; esac; done
make() { aws iam create-role --role-name "tftest-ci-$1" --assume-role-policy-document "file://$W/$2.json" --description "Terraform CI testing lab" --tags Key=purpose,Value=terraform-ci-testing-lab >/dev/null
  aws iam put-role-policy --role-name "tftest-ci-$1" --policy-name main --policy-document "file://$W/$3.json"; echo "made tftest-ci-$1"; }
make lambda-good trust-lambda lambda-write; make lambda-wrong-trust trust-ec2 lambda-write; make lambda-no-write trust-lambda lambda-no-write; make lambda-not-allowed trust-lambda lambda-write
make runner-fixed trust-runner runner-fixed; make runner-reader trust-runner runner-reader
