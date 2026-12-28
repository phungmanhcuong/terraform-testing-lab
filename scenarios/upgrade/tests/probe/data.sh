#!/bin/bash
# data.sh write|read|empty <table> <bucket>
set -e; f=ok
case $1 in
  write) aws dynamodb put-item --table-name "$2" --item '{"pk":{"S":"order-1"}}'; echo invoice | aws s3 cp - "s3://$3/invoice.txt" ;;
  read) f=$(aws dynamodb get-item --table-name "$2" --key '{"pk":{"S":"order-1"}}' --query Item.pk.S --output text 2>/dev/null || echo error),$(aws s3 cp "s3://$3/invoice.txt" - 2>/dev/null || echo error) ;;
  empty) aws s3 rm "s3://$3/invoice.txt" >/dev/null ;;
esac
printf '{"found":"%s"}' "$f"
