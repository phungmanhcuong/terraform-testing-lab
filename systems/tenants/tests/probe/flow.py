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


db, s3 = boto3.client("dynamodb"), boto3.client("s3")
found = {}
for tenant, store in q.items():
    store = json.loads(store)
    if step == "write":
        db.put_item(TableName=store["table"], Item={"id": {"S": "1"}, "owner": {"S": tenant}})
        s3.put_object(Bucket=store["bucket"], Key="owner", Body=tenant.encode())
        continue
    row = db.get_item(TableName=store["table"], Key={"id": {"S": "1"}}).get("Item", {}).get("owner", {}).get("S", "none")
    try:
        file = s3.get_object(Bucket=store["bucket"], Key="owner")["Body"].read().decode()
    except s3.exceptions.NoSuchKey:
        file = "none"
    found[tenant] = f"{row} {file}"
print(json.dumps(found))
