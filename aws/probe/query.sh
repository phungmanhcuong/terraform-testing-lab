#!/bin/bash
# The index is updated a moment after the write, so try for up to 20 seconds.
for _ in $(seq 10); do
  pk=$(aws dynamodb query --region us-east-1 --table-name "$1" --index-name status-index \
    --key-condition-expression '#s = :v' --expression-attribute-names '{"#s":"status"}' \
    --expression-attribute-values '{":v":{"S":"new"}}' --query 'Items[0].pk.S' --output text) || exit 1
  [ "$pk" != None ] && break
  sleep 2
done
printf '{"pk":"%s"}' "$pk"
