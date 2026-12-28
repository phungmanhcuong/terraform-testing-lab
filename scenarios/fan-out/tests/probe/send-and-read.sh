#!/bin/bash
# Sends one message of each type, then reads both queues.
set -e
for t in order_paid product_changed; do
  aws sns publish --topic-arn "$1" --message "$t" --message-attributes "{\"type\":{\"DataType\":\"String\",\"StringValue\":\"$t\"}}" >/dev/null
done
read_all() { aws sqs receive-message --queue-url "$1" --max-number-of-messages 10 --query 'join(`,`, sort(Messages[].Body || `[]`))' --output text | tr -d '"\n' | cut -c1-200; }
printf '{"billing":"%s","search":"%s"}' "$(read_all "$2")" "$(read_all "$3")"
