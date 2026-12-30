import boto3, json, os, sys
step, q = sys.argv[1], json.load(sys.stdin)
wait = 5 if os.environ.get("ASK_REAL_AWS") else 0  # the simulator answers at once


def read(url, delete=True):
    """All messages that wait in a queue, in the order in which they come."""
    sqs, got = boto3.client("sqs"), []
    while m := sqs.receive_message(QueueUrl=url, MaxNumberOfMessages=10, WaitTimeSeconds=wait).get("Messages"):
        for x in m:
            got.append(x["Body"])
            if delete:
                sqs.delete_message(QueueUrl=url, ReceiptHandle=x["ReceiptHandle"])
    return got


def order(id, amount, physical, type="order_paid", source="shop.orders"):
    return {"EventBusName": q["bus"], "Source": source, "DetailType": type,
            "Detail": json.dumps({"id": id, "amount": amount, "physical": physical})}


events = boto3.client("events")
entries = [order("small", 20, True), order("big", 2000, False), order("edge", 1000, True),
           order("cancelled", 3000, True, type="order_cancelled"), order("test", 5000, True, source="shop.test")]
r = events.put_events(Entries=entries)
assert r["FailedEntryCount"] == 0, r


def short(body):
    b = json.loads(body)
    return f"{b.get('order')}={b.get('amount')}"


found = {k: ",".join(sorted(short(b) for b in read(q[k]))) for k in ("billing", "warehouse", "review")}
# The archive counts its events only much later. So the probe asks AWS which of the five events fit its pattern.
pattern = events.describe_archive(ArchiveName=q["bus"]).get("EventPattern")
found["archived"] = str(sum(not pattern or events.test_event_pattern(EventPattern=pattern, Event=json.dumps(
    {"id": "1", "account": "111122223333", "time": "2026-01-01T00:00:00Z", "region": "eu-west-1", "resources": [],
     "source": e["Source"], "detail-type": e["DetailType"], "detail": json.loads(e["Detail"])}))["Result"] for e in entries))
print(json.dumps(found))
