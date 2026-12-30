#!/bin/bash
# Sends one message of each type, then reads both queues. AWS hands out messages in portions, so each queue is read until it is empty.
set -e
for t in order_paid product_changed; do
  aws sns publish --topic-arn "$1" --message "$t" --message-attributes "{\"type\":{\"DataType\":\"String\",\"StringValue\":\"$t\"}}" >/dev/null
done
wait=${ASK_REAL_AWS:+5} # the simulator delivers at once
read_all() {
  local all="" got
  while got=$(aws sqs receive-message --queue-url "$1" --max-number-of-messages 10 --wait-time-seconds "${wait:-0}" --visibility-timeout 300 --query 'Messages[].Body' --output text) && [ -n "$got" ] && [ "$got" != None ]; do
    all="$all$got"$'\n'
  done
  tr '\t' '\n' <<<"$all" | grep . | sort | tr -d '"' | paste -sd , - | cut -c1-200
}
printf '{"billing":"%s","search":"%s"}' "$(read_all "$2")" "$(read_all "$3")"
