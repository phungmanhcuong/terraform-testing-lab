"""SQS"""
from layer import after


@after("sqs", "GetQueueAttributes")
def whole_seconds(call):
    a = call.answer.get("Attributes", {})
    for k in ("CreatedTimestamp", "LastModifiedTimestamp"):
        if k in a:
            a[k] = str(int(float(a[k])))
