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


import time

db, sfn = boto3.client("dynamodb"), boto3.client("stepfunctions")
db.put_item(TableName=q["stock"], Item={"id": {"S": "lamp"}, "amount": {"N": "10"}})
db.put_item(TableName=q["money"], Item={"id": {"S": "ann"}, "amount": {"N": "100"}})


def value(table, id, field, type):
    return db.get_item(TableName=q[table], Key={"id": {"S": id}}).get("Item", {}).get(field, {}).get(type, "none")


def order(run, id, quantity, price):
    body = json.dumps({"id": id, "item": "lamp", "customer": "ann", "quantity": quantity, "price": price})
    e = sfn.start_execution(stateMachineArn=q["workflow"], name=run, input=body)["executionArn"]
    for _ in range(60):
        status = sfn.describe_execution(executionArn=e)["status"]
        if status != "RUNNING":
            break
        time.sleep(0.25)
    return f"{status} {value('orders', id, 'status', 'S')}, stock {value('stock', 'lamp', 'amount', 'N')}, money {value('money', 'ann', 'amount', 'N')}"


print(json.dumps({
    "good": order("r1", "o1", 3, 30),
    "same_order_again": order("r2", "o1", 3, 30),
    "no_stock": order("r3", "o2", 50, 10),
    "no_money": order("r4", "o3", 2, 500),
}))
