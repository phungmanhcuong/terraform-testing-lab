#!/bin/bash
# Double check on real AWS with the AWS CLI, in us-east-1. Usage: run-aws-cli.sh read | top | live
# read: only asks AWS, creates nothing. live: short-lived topics, queues, tables, buckets and one empty network, all named tftest-.
# top: EC2, KMS, CloudTrail and CloudFront; creates nothing. Only the question "is it public?" is paid: three requests, under one US cent.
# Run ./run-scenarios.sh first, and for top ./run-top-services.sh: it prepares the folders used here.
. "$(dirname "$0")/lib.sh"; export AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1; B=$W/scenarios; O=$L/results/aws-cli; mkdir -p "$O"
acc=$(aws sts get-caller-identity --query Account --output text) || exit 2
[ "$(printf %s "$acc" | openssl dgst -sha256 -r | cut -c1-8)" = "$(cat "$L/.expected-account")" ] || { echo "not the expected AWS account: stopped"; exit 2; }
say() { hide | tee -a "$F"; }
variant() { # variant <scenario> <label> <folder> [patch]
  rm -rf "$3"; mkdir -p "$3"; cp "$L/scenarios/$1/main.tf" "$3/"; ln -s "$B/base-$1/.terraform" "$3/.terraform"; cp "$B/base-$1/.terraform.lock.hcl" "$3/"; [ -z "$4" ] || patch -s "$3/main.tf" "$4"; }
each() { echo "0-good"; for p in "$L/scenarios/$1"/faults/*.patch; do echo "$(basename "$p" .patch) $p"; done; }

if [ "$1" = read ]; then
  F=$O/workflow.txt; : >"$F"
  while read -r n p; do d=$W/cli/workflow-$n; variant workflow "$n" "$d" "$p"
    fn=$(for f in reserve pay ship undo; do printf '"%s":"arn:aws:lambda:us-east-1:111122223333:function:%s",' $f $f; done)
    (cd "$d" && echo 'jsonencode({ StartAt = "Reserve", States = local.states })' | "$T" console -var name=order -var role_arn=arn:aws:iam::111122223333:role/order -var "function_arns={${fn%,}}") | python3 -c 'import json,sys; print(json.loads(sys.stdin.read()))' >"$d/definition.json"
    kind=STANDARD; grep -q '"EXPRESS"' "$d/main.tf" && kind=EXPRESS
    echo "$n|$(aws stepfunctions validate-state-machine-definition --type $kind --definition "file://$d/definition.json" --severity WARNING --query 'join(` `, [result, join(`, `, diagnostics[].join(`: `, [severity, code, message]))])' --output text 2>&1)" | say; done < <(each workflow)
  F=$O/access.txt; : >"$F"
  while read -r n p; do { d=$W/cli/access-$n; variant access "$n" "$d" "$p"
    (cd "$d" && printf 'provider "aws" {\n region="us-east-1"\n access_key="fake"\n secret_key="fake"\n skip_credentials_validation=true\n skip_requesting_account_id=true\n skip_metadata_api_check=true\n}\n' >p.tf
      "$T" plan -input=false -no-color -refresh=false -out=plan -var name=shop -var account_id=111122223333 -var tool_role_arn=arn:aws:iam::444455556666:role/tool -var external_id=agreed-text -var boundary_arn=arn:aws:iam::111122223333:policy/limit >/dev/null
      "$T" show -json plan | python3 -c 'import json,sys
for r in json.load(sys.stdin)["prior_state"]["values"]["root_module"]["resources"]: open(r["name"]+".json","w").write(r["values"]["json"]); json.dump([r["values"]["json"]],open(r["name"]+"-list.json","w"))')
    a=$(for k in rights:IDENTITY_POLICY trust:RESOURCE_POLICY; do x=(); [ "${k%%:*}" = trust ] && x=(--validate-policy-resource-type AWS::IAM::AssumeRolePolicyDocument); aws accessanalyzer validate-policy --policy-type ${k##*:} ${x[@]+"${x[@]}"} --policy-document "file://$d/${k%%:*}.json" --query 'findings[].[findingType,issueCode]' --output text | tr '\t\n' ': '; done)
    sim() { aws iam simulate-custom-policy --policy-input-list "file://$d/rights-list.json" --action-names "$1" --resource-arns "$2" ${3:+--context-entries "$3"} --query 'EvaluationResults[0].EvalDecision' --output text; }
    echo "$n|analyzer: ${a:-no findings}|read a file: $(sim s3:GetObject arn:aws:s3:::shop-files/a.txt)|pass admin role: $(sim iam:PassRole arn:aws:iam::111122223333:role/admin ContextKeyName=iam:PassedToService,ContextKeyType=string,ContextKeyValues=lambda.amazonaws.com)|delete a table: $(sim dynamodb:DeleteTable arn:aws:dynamodb:us-east-1:111122223333:table/orders)" | hide >"$O/access-$n.row"; } & done < <(each access); wait; cat "$O"/access-*.row | tee "$F"; rm -f "$O"/access-*.row
  F=$O/sizes.txt; : >"$F"
  for c in db.t4g.micro db.m7g.large; do echo "$c with PostgreSQL 17|offers: $(aws rds describe-orderable-db-instance-options --engine postgres --db-instance-class $c --query "OrderableDBInstanceOptions[?starts_with(EngineVersion,'17')].Engine" --output text | wc -w | tr -d ' ')|with standby: $(aws rds describe-orderable-db-instance-options --engine postgres --db-instance-class $c --query "OrderableDBInstanceOptions[?starts_with(EngineVersion,'17')&&MultiAZCapable].Engine" --output text | wc -w | tr -d ' ')" | say; done
  for c in t3.small.search t3.small; do echo "OpenSearch 2.19 with $c|$(aws opensearch describe-instance-type-limits --instance-type $c --engine-version OpenSearch_2.19 --query 'LimitsByRole.data.InstanceLimits.InstanceCountLimits.MaximumInstanceCount' --output text 2>&1 | tr '\n' ' ' | cut -c1-220)" | say; done
  exit
fi
if [ "$1" = top ]; then
  F=$O/top-services.txt; : >"$F"
  image=$(aws ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 --query Parameter.Value --output text)
  echo "image|first disk and processor: $(aws ec2 describe-images --image-ids "$image" --query 'Images[0].[RootDeviceName,Architecture]' --output text | tr '\t' ' ')" | say
  for t in t3.micro t4g.micro; do echo "ec2 server $t, dry run|$(aws ec2 run-instances --dry-run --image-id "$image" --instance-type $t 2>&1 | tr '\n' ' ' | sed 's/.*occurred //' | cut -c1-200)" | say; done
  ids=$({ aws cloudfront list-cache-policies --type managed --query 'CachePolicyList.Items[].CachePolicy.[Id,CachePolicyConfig.Name]' --output text
    aws cloudfront list-origin-request-policies --type managed --query 'OriginRequestPolicyList.Items[].OriginRequestPolicy.[Id,OriginRequestPolicyConfig.Name]' --output text
    aws cloudfront list-response-headers-policies --type managed --query 'ResponseHeadersPolicyList.Items[].ResponseHeadersPolicy.[Id,ResponseHeadersPolicyConfig.Name]' --output text; } | tr '\t' ' ')
  sed -nE 's/.*"([0-9a-f-]{36})" # (.*)/\1 Managed-\2/p' "$L/top-services/cloudfront/main.tf" | while read -r id name; do echo "cloudfront $name|$(grep -qx "$id $name" <<<"$ids" && echo "same ID in AWS" || echo "NOT FOUND")" | say; done
  for p in good "$L"/top-services/kms/faults/*.patch; do n=$(basename "$p" .patch); d=$W/cli/kms-$n; rm -rf "$d"; mkdir -p "$d"; cp "$L/top-services/kms/main.tf" "$d/"; ln -s "$W/top-services/base-kms/.terraform" "$d/.terraform"; cp "$W/top-services/base-kms/.terraform.lock.hcl" "$d/"; [ "$p" = good ] || patch -s "$d/main.tf" "$p"
    (cd "$d" && echo 'jsonencode({ Version = "2012-10-17", Statement = [for sid, s in local.statements : merge({ Sid = sid, Effect = "Allow", Resource = "*" }, s)] })' | "$T" console -var name=shop-data -var account_id=111122223333 -var admin_role_arn=arn:aws:iam::111122223333:role/key-admin -var 'user_role_arns=["arn:aws:iam::111122223333:role/shop"]' | python3 -c 'import json,sys; print(json.loads(sys.stdin.read()))' >policy.json)
    cmp -s "$d/policy.json" "$W/cli/kms-good/policy.json" && [ "$p" != good ] && continue # this fault does not change the policy
    x=$(aws accessanalyzer validate-policy --policy-type RESOURCE_POLICY --policy-document "file://$d/policy.json" --query 'findings[].[findingType,issueCode]' --output text 2>&1 | tr '\n\t' '  ')
    case $n in good|3-*|7-*) pub=$(aws accessanalyzer check-no-public-access --resource-type AWS::KMS::Key --policy-document "file://$d/policy.json" --query result --output text 2>&1);; *) pub="not asked";; esac
    echo "kms $n|findings: ${x:-none}|not public: $pub" | say; done
  ev=$L/top-services/cloudtrail/tests/probe/events.json
  for p in good "$L"/top-services/cloudtrail/faults/*.patch; do n=$(basename "$p" .patch); d=$W/cli/trail-$n; rm -rf "$d"; mkdir -p "$d"; cp "$L/top-services/cloudtrail/main.tf" "$d/"; [ "$p" = good ] || patch -s "$d/main.tf" "$p"
    sed -n '/alerts = {/,/^  }/p' "$d/main.tf" >"$d/filters.txt"; cmp -s "$d/filters.txt" "$W/cli/trail-good/filters.txt" && [ "$p" != good ] && continue # this fault does not change the filters
    python3 - "$d/filters.txt" "$ev" "$d" <<'PY'
import json, re, sys
events = json.load(open(sys.argv[2]))
json.dump([json.dumps(e) for e in events.values()], open(sys.argv[3] + "/events.json", "w"))
for name, text in re.findall(r'^    ([\w-]+) *= (".*")$', open(sys.argv[1]).read(), re.M):
    open(f"{sys.argv[3]}/{name}.filter", "w").write(json.loads(text))
PY
    hits=$(for f in "$d"/*.filter; do echo "$(basename "$f" .filter): $(aws logs test-metric-filter --filter-pattern "file://$f" --log-event-messages "file://$d/events.json" --query 'matches[].eventNumber' --output text | tr '\t' ' ')"; done | paste -sd ';' -)
    echo "cloudtrail $n|events found by each filter: $hits" | say; done
  exit
fi
[ "$1" = live ] || { echo "say read, top, or live [single|regions|fan-out|upgrade]"; exit 2; }; part=${2:-all}; is() { [ "$part" = all ] || [ "$part" = "$1" ]; }
P=tftest-$(openssl rand -hex 4); echo "this run: $P"
left() { { aws sns list-topics --query 'Topics[].TopicArn' --output text; aws sqs list-queues --queue-name-prefix "$P" --query QueueUrls --output text; aws dynamodb list-tables --query TableNames --output text; aws s3api list-buckets --query 'Buckets[].Name' --output text; aws ec2 describe-vpcs --filters "Name=tag:Name,Values=$P*" --query 'Vpcs[].VpcId' --output text; } | tr '\t' '\n' | grep -E "$P|^vpc-"; }
clean() { trap '' INT TERM; for x in $(left); do echo "removing left-over $x" | hide; case $x in
    arn:*sns*) aws sns delete-topic --topic-arn "$x";; https:*) aws sqs delete-queue --queue-url "$x";;
    vpc-*) for s in $(aws ec2 describe-subnets --filters "Name=vpc-id,Values=$x" --query 'Subnets[].SubnetId' --output text); do aws ec2 delete-subnet --subnet-id "$s"; done; aws ec2 delete-vpc --vpc-id "$x";;
    *) if aws s3api list-buckets --query "Buckets[].Name" --output text | tr "\t" "\n" | grep -qx "$x"; then aws s3 rb "s3://$x" --force >/dev/null; else aws dynamodb delete-table --table-name "$x" >/dev/null; fi;; esac; done
  sleep 5; echo "left in AWS after the run: $(left | wc -l | tr -d ' ')" | tee "$O/clean.txt"; }
trap clean EXIT; trap 'exit 130' INT TERM
prov='provider "aws" {\n region="us-east-1"\n default_tags {\n tags = { purpose = "terraform-testing-lab" }\n }\n}\n'
tfrun() { "$T" "$@" -input=false -no-color -auto-approve >>log.txt 2>&1; }
fanout() { local n=$1 d=$W/cli/fan-out-$1 F=$O/fan-out-$1.row; variant fan-out "$n" "$d" "$2"; cd "$d" || return; printf "$prov" >p.tf
  printf 'name = "%s-f%s"\nsubscribers = { billing = ["order_paid"], search = ["order_paid", "product_changed"] }\n' "$P" "${n%%-*}" >terraform.tfvars
  tfrun apply || { echo "fan-out $n|apply failed: $(grep -m1 '^Error' log.txt)" | hide >"$F"; return; }
  local t b s; t=$("$T" output -raw topic_arn); b=$("$T" output -json queue_urls | python3 -c 'import json,sys;print(json.load(sys.stdin)["billing"])'); s=${b%billing}search
  for m in order_paid product_changed; do aws sns publish --topic-arn "$t" --message $m --message-attributes "{\"type\":{\"DataType\":\"String\",\"StringValue\":\"$m\"}}" >/dev/null; done
  got() { local a="" i; for i in 1 2 3 4; do a="$a $(aws sqs receive-message --queue-url "$1" --wait-time-seconds 4 --max-number-of-messages 10 --query 'Messages[].Body' --output text | sed 's/None//')"; done; case $a in *Notification*) echo "wrapped messages";; *) echo $(tr ' \t' '\n\n' <<<"$a" | grep . | sort);; esac; }
  echo "fan-out $n|billing got: $(got "$b")|search got: $(got "$s")" | hide >"$F"; tfrun destroy; }
upgrade() { local n=$1 d=$W/cli/upgrade-$1 F=$O/upgrade-$1.row N=$P-u${1%%-*} r; variant upgrade "$n" "$d" "$2"; cd "$d" || return; mv main.tf v2; cp "$L/scenarios/upgrade/tests/version-1/main.tf" main.tf; printf "$prov" >p.tf
  printf 'name = "%s"\nfolders = ["invoices", "photos"]\n' "$N" >terraform.tfvars
  tfrun apply || { echo "upgrade $n|version 1 failed" >"$F"; return; }
  bash "$L/scenarios/upgrade/tests/probe/data.sh" write "$N-orders" "$N-invoices" >/dev/null; cp v2 main.tf; r="applied"; tfrun apply || r="failed: $(grep -m1 '^Error' log.txt | grep -oE 'BucketNotEmpty|[A-Za-z]+Exception|^Error.{0,60}' | head -1)"
  echo "upgrade $n|version 2 $r|order and invoice: $(bash "$L/scenarios/upgrade/tests/probe/data.sh" read "$N-orders" "$N-invoices" | python3 -c 'import json,sys;print(json.load(sys.stdin)["found"])')|recovery: $(aws dynamodb describe-continuous-backups --table-name "$N-orders" --query ContinuousBackupsDescription.PointInTimeRecoveryDescription.PointInTimeRecoveryStatus --output text 2>&1 | tail -1 | cut -c1-60)" | hide >"$F"
  for b in $(aws s3api list-buckets --query 'Buckets[].Name' --output text | tr '\t' '\n' | grep "^$N-"); do aws s3 rm "s3://$b" --recursive >/dev/null; done; tfrun destroy; }
single() { local v a b; F=$O/single.txt; : >"$F"
  v=$(aws ec2 create-vpc --cidr-block 10.0.0.0/16 --tag-specifications "ResourceType=vpc,Tags=[{Key=Name,Value=$P}]" --query Vpc.VpcId --output text); for i in 1 2; do echo "same subnet range, try $i|$(aws ec2 create-subnet --vpc-id "$v" --cidr-block 10.0.32.0/20 --query 'Subnet.State' --output text 2>&1 | tail -1 | grep -oE 'InvalidSubnet.Conflict|available|pending' )" | say; done
  aws s3api create-bucket --bucket "$P-rule" >/dev/null; aws s3api put-bucket-versioning --bucket "$P-rule" --versioning-configuration Status=Enabled
  for k in NoncurrentVersionTransitions:NoncurrentDays Transitions:Days; do for a in 30 10; do b=$(aws s3api put-bucket-lifecycle-configuration --bucket "$P-rule" --lifecycle-configuration "{\"Rules\":[{\"ID\":\"x\",\"Status\":\"Enabled\",\"Filter\":{},\"${k%:*}\":[{\"${k#*:}\":$a,\"StorageClass\":\"STANDARD_IA\"}]}]}" 2>&1 >/dev/null | tail -1 | cut -c1-260); echo "${k%:*} to STANDARD_IA after $a days|${b:-accepted, saved as $(aws s3api get-bucket-lifecycle-configuration --bucket "$P-rule" --query "Rules[0].${k%:*}[0].${k#*:}" --output text) days}" | say; done; done; }
regions() { local n=$1 d=$W/cli/two-regions-$1 F=$O/two-regions-$1.row; variant two-regions "$n" "$d" "$2"; cd "$d" || return; printf "$prov" >p.tf # only the buckets and their versions: copying would need an IAM role
  printf 'name = "%s-r%s"\ncopy_role_arn = "arn:aws:iam::111122223333:role/copy"\nregions = { main = "us-east-1", copy = "us-west-2" }\n' "$P" "${n%%-*}" >terraform.tfvars
  local r=applied; tfrun apply -target=aws_s3_bucket_versioning.this || r="failed: $(grep -A1 -m1 '^Error' log.txt | tr '\n' ' ' | cut -c1-260)"
  echo "two-regions $n|$r|versions: main $(aws s3api get-bucket-versioning --bucket "$P-r${n%%-*}-main" --query Status --output text 2>&1 | tail -1 | cut -c1-80), copy $(aws s3api get-bucket-versioning --region us-west-2 --bucket "$P-r${n%%-*}-copy" --query Status --output text 2>&1 | tail -1 | cut -c1-80)" | hide >"$F"; tfrun destroy; }
rm -f "$O"/*.row
is single && single &
is regions && while read -r n p; do case $n in 0*|2*) regions "$n" "$p" & ;; esac; done < <(each two-regions)
is fan-out && while read -r n p; do fanout "$n" "$p" & done < <(each fan-out)
wait # then the next group, to keep the number of programs low
is upgrade && while read -r n p; do upgrade "$n" "$p" & done < <(each upgrade); wait
for k in fan-out upgrade two-regions; do ls "$O/$k"-*.row >/dev/null 2>&1 && cat "$O/$k"-*.row | tee "$O/$k.txt"; done; rm -f "$O"/*.row
