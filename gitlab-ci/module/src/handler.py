import os

import boto3

table = boto3.resource("dynamodb").Table(os.environ["TABLE"])


def handler(event, context):
    table.put_item(Item={"pk": "item-1"})
    return {"found": table.get_item(Key={"pk": "item-1"}, ConsistentRead=True)["Item"]["pk"]}
