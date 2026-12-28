import boto3, json, os, sys
from urllib.parse import unquote_plus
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


s3, db = boto3.client("s3"), boto3.client("dynamodb")


def worker():
    """The worker of this system: takes messages, counts lines, writes a result, remembers the file."""
    done = []
    for body in read(q["QUEUE"]):
        for r in json.loads(body).get("Records", []):
            key = unquote_plus(r["s3"]["object"]["key"])  # file names are encoded in the message
            try:
                db.put_item(TableName=q["TABLE"], Item={"file": {"S": key}}, ConditionExpression="attribute_not_exists(#f)",
                            ExpressionAttributeNames={"#f": "file"})
            except db.exceptions.ConditionalCheckFailedException:
                continue
            lines = s3.get_object(Bucket=q["BUCKET"], Key=key)["Body"].read().count(b"\n")
            s3.put_object(Bucket=q["BUCKET"], Key=q["RESULTS"] + key.split("/")[-1], Body=f"{lines} lines".encode())
            done.append(key)
    return ",".join(sorted(done)) or "nothing"


if step == "upload":
    read(q["QUEUE"])  # AWS sends a test message when the notification is made
    for key in ("in/a.csv", "in/readme.txt", "other/b.csv"):
        s3.put_object(Bucket=q["BUCKET"], Key=key, Body=b"1\n2\n3\n")
    found = {"worked_on": worker()}
    try:
        found["result"] = s3.get_object(Bucket=q["BUCKET"], Key="out/a.csv")["Body"].read().decode()
    except s3.exceptions.NoSuchKey:
        found["result"] = "no result"
    found["second_time"] = worker()
elif step == "repeat":
    s3.put_object(Bucket=q["BUCKET"], Key="in/a.csv", Body=b"1\n2\n3\n")
    found = {"worked_on": worker()}
else:
    s3.delete_object(Bucket=q["BUCKET"], Key="in/a.csv")
    found = {"messages": str(len(read(q["QUEUE"])))}
print(json.dumps(found))
