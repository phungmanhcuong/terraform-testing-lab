import boto3, json, os, sys
step, q = sys.argv[1], json.load(sys.stdin)
wait = 0 if os.environ.get("AWS_ENDPOINT_URL") else 5  # the simulator answers at once


def read(url, delete=True):
    """All messages that wait in a queue, in the order in which they come."""
    sqs, got = boto3.client("sqs"), []
    while m := sqs.receive_message(QueueUrl=url, MaxNumberOfMessages=10, WaitTimeSeconds=wait).get("Messages"):
        for x in m:
            got.append(x["Body"])
            if delete:
                sqs.delete_message(QueueUrl=url, ReceiptHandle=x["ReceiptHandle"])
    return got


sns, sqs = boto3.client("sns"), boto3.client("sqs")


def pay(who, text):
    sns.publish(TopicArn=q["topic"], Message=text, MessageGroupId=who)


if step == "pay":
    for who, text in (("ann", "ann-1"), ("bob", "bob-1"), ("ann", "ann-2"), ("ann", "ann-2"), ("ann", "ann-3")):
        pay(who, text)
    found = {}
    for reader in ("ledger", "mail"):
        got = read(q[reader])
        for who in ("ann", "bob"):
            found[f"{reader}_{who}"] = ",".join(x[:20] for x in got if who in x)
else:
    pay("eve", "broken")
    read(q["mail"])
    tries = 0
    while tries < 10:  # takes the message, and gives it back as if the work had failed
        m = sqs.receive_message(QueueUrl=q["ledger"], WaitTimeSeconds=wait).get("Messages")
        if not m:
            break
        tries += 1
        sqs.change_message_visibility(QueueUrl=q["ledger"], ReceiptHandle=m[0]["ReceiptHandle"], VisibilityTimeout=0)
    found = {"tries": str(tries), "put_aside": ",".join(read(q["ledger_failed"])) or "nothing"}
print(json.dumps(found))
