"""SQS"""
import json

from layer import Refuse, after, before


@after("sqs", "GetQueueAttributes")
def whole_seconds(call):
    a = call.answer.get("Attributes", {})
    for k in ("CreatedTimestamp", "LastModifiedTimestamp"):
        if k in a:
            a[k] = str(int(float(a[k])))


@before("sqs", "CreateQueue", "SetQueueAttributes")
def same_kind(call):
    """A queue that keeps the order needs a queue for failed messages that does the same."""
    a = call.params.get("Attributes") or {}
    text = a.get("RedrivePolicy")
    name = call.params.get("QueueName") or call.params["QueueUrl"].split("/")[-1]
    if text and json.loads(text).get("deadLetterTargetArn", "").endswith(".fifo") != name.endswith(".fifo"):
        raise Refuse("InvalidParameterValue", f"Value {text} for parameter RedrivePolicy is invalid. Reason: Dead-letter queue must be same type of queue as the source..", 400)
