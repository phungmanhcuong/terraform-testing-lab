"""SNS, SQS, S3 events and EventBridge: a queue only takes messages that its policy allows, and messages look like those of AWS."""
import itertools, json, random, string, uuid

import moto.s3.notifications as s3_events
from moto.sns.models import Subscription

from layer import ACCOUNT, Ready, Refuse, after, backend, before, instead
from people import ME, decide


def queue(arn):
    region, name = arn.split(":")[3], arn.split(":")[-1]
    return backend("sqs", region).queues.get(name)


def takes(arn, service, source):
    """Does the policy of this queue let the AWS service send, for this source?"""
    q = queue(arn)
    if q is None:
        return False
    policy = q.policy if isinstance(q.policy, dict) else json.loads(q.policy) if q.policy else {}
    names = [service, "*"]
    return decide(policy, names, "sqs:SendMessage", arn, {"aws:sourcearn": source, "aws:sourceaccount": ACCOUNT}) == "Allow"


# -- topics
_deliver = Subscription.publish


def deliver(self, *a, **k):
    if self.protocol == "sqs" and not takes(self.endpoint, "sns.amazonaws.com", self.topic.arn):
        return None  # AWS drops the message without a word
    return _deliver(self, *a, **k)


Subscription.publish = deliver
RATES = ("Application", "Firehose", "HTTP", "Lambda", "SQS")
NUMBER, SENT = itertools.count(1), {}


@after("sns", "GetTopicAttributes")
def topic(call):
    a = call.answer["Attributes"]
    if not a.get("DeliveryPolicy"):
        a.pop("DeliveryPolicy", None)
    for r in RATES:
        a.setdefault(r + "SuccessFeedbackSampleRate", "0")
    policy = json.loads(a["EffectiveDeliveryPolicy"])
    if "http" not in policy:
        policy.pop("guaranteed", None)
        for k in ("sicklyRetryPolicy", "throttlePolicy"):
            policy.pop(k, None)
        a["EffectiveDeliveryPolicy"] = json.dumps({"http": {**policy, "disableSubscriptionOverrides": False, "defaultRequestPolicy": {"headerContentType": "text/plain; charset=UTF-8"}}})


@after("sns", "GetSubscriptionAttributes")
def subscription(call):
    call.answer["Attributes"]["SubscriptionPrincipal"] = ME


_post = Subscription.get_post_data


def envelope(self, message, message_id, subject, message_attributes=None):
    """The wrapping of a message: each reader has its own address to leave, and a topic that keeps the order signs nothing."""
    data = _post(self, message, message_id, subject, message_attributes)
    data["UnsubscribeURL"] = f"https://sns.{self.topic.arn.split(':')[3]}.amazonaws.com/?Action=Unsubscribe&SubscriptionArn={self.arn}"
    if self.topic.arn.endswith(".fifo"):
        for k in ("Signature", "SignatureVersion", "SigningCertURL"):
            data.pop(k, None)
        data["SequenceNumber"] = CURRENT.get("number")
    else:
        data["SignatureVersion"] = "1"
    return data


Subscription.get_post_data, CURRENT = envelope, {}


def fifo_key(p):
    return p["TopicArn"], p.get("MessageDeduplicationId") or p.get("Message"), p.get("MessageGroupId")


@before("sns", "Publish")
def repeated(call):
    """A topic that keeps the order drops a message that it knows already."""
    p = call.params
    if not p.get("TopicArn", "").endswith(".fifo"):
        return
    topic = call.state().topics.get(p["TopicArn"])
    if topic is not None and not p.get("MessageDeduplicationId") and str(topic.content_based_deduplication).lower() != "true":
        raise Refuse("InvalidParameter", "Invalid parameter: The topic should either have ContentBasedDeduplication enabled or MessageDeduplicationId provided explicitly", 400)
    if fifo_key(p) in SENT:
        raise Ready(dict(zip(("MessageId", "SequenceNumber"), SENT[fifo_key(p)])))
    CURRENT["number"] = f"1{next(NUMBER) * 1000 + 2000:019d}"


@after("sns", "Publish")
def number(call):
    p = call.params
    if p.get("TopicArn", "").endswith(".fifo"):
        key = fifo_key(p)
        SENT[key] = call.answer["MessageId"], CURRENT["number"]
        call.answer["MessageId"], call.answer["SequenceNumber"] = SENT[key]


# -- files in buckets
def request_ids():
    pick = lambda n, more="": "".join(random.choices(string.ascii_uppercase + string.digits + more, k=n))
    return pick(16), pick(75, string.ascii_lowercase + "+/") + "="


_event, _test = s3_events._get_s3_event, s3_events._get_test_event


def file_event(event_name, bucket, key, notification_id):
    e = _event(event_name, bucket, key, notification_id)
    r = e["Records"][0]
    short, long = request_ids()
    r["eventVersion"] = "2.7"
    r.update(userIdentity={"principalId": "AWS:AIDAJ2UCCR6DPCEXAMPLE"}, requestParameters={"sourceIPAddress": "203.0.113.7"},
             responseElements={"x-amz-request-id": short, "x-amz-id-2": long})
    r["s3"]["bucket"]["ownerIdentity"] = {"principalId": "A3NL1KOZZKExample"}
    r["s3"]["object"]["key"] = r["s3"]["object"]["key"].replace("%2F", "/")
    if isinstance(key, Marker):
        r["s3"]["object"].pop("size", None)
        if key.version_id == "null":
            r["s3"]["object"].pop("eTag", None)
    r["s3"]["object"]["sequencer"] = uuid.uuid4().hex[:18].upper()
    return e


def test_event(name):
    e = _test(name)
    e["RequestId"], e["HostId"] = request_ids()
    return e


s3_events._get_s3_event, s3_events._get_test_event = file_event, test_event


class Marker:
    """What is left of a deleted file."""

    def __init__(self, name, version):
        self.name, self.version_id, self.etag, self.size = name, version, '"d41d8cd98f00b204e9800998ecf8427e"', 0


@after("s3", "DeleteObject")
def deleted(call):
    """AWS also tells that a file is gone. Moto says nothing."""
    b = backend("s3").buckets.get(call.uri["Bucket"])
    if b is None or call.params.get("versionId"):
        return
    kinds = s3_events.S3NotificationEvent
    kind = kinds.OBJECT_REMOVED_DELETE_MARKER_CREATED_EVENT if call.answer.get("DeleteMarker") else kinds.OBJECT_REMOVED_DELETE_EVENT
    s3_events.send_event(ACCOUNT, kind, b, Marker(call.uri["Key"], call.answer.get("VersionId") or "null"))


@before("s3", "PutBucketNotificationConfiguration")
def queue_must_allow(call):
    from xml.etree import ElementTree
    for x in ElementTree.fromstring(call.body).iter():
        if x.tag.endswith("}Queue") and not takes(x.text, "s3.amazonaws.com", "arn:aws:s3:::" + call.uri["Bucket"]):
            raise Refuse("InvalidArgument", "Unable to validate the following destination configurations", 400)


# -- events
@after("events", "DescribeArchive")
def counted_later(call):
    """AWS counts the events of an archive only much later."""
    call.answer["EventCount"] = call.answer["SizeBytes"] = 0


@instead("events", "TestEventPattern")
def pattern(call):
    from moto.events.models import EventPattern
    return {"Result": bool(EventPattern.load(call.params["EventPattern"]).matches_event(json.loads(call.params["Event"])))}


from moto.events.models import Rule

_send = Rule._send_to_sqs_queue


def to_queue(self, resource_id, event, group_id=None):
    for t in self.targets:  # a value that is not in the event becomes an empty text; moto leaves <name> in the message
        paths = (t.get("InputTransformer") or {}).get("InputPathsMap") or {}
        if t.get("Arn", "").endswith(":" + resource_id) and paths:
            text = event if isinstance(event, str) else json.dumps(event)
            for name in paths:
                text = text.replace(f"<{name}>", "")
            event = text if isinstance(event, str) else json.loads(text)
    arn = f"arn:aws:sqs:{self.region_name}:{ACCOUNT}:{resource_id}"
    if takes(arn, "events.amazonaws.com", self.arn):
        return _send(self, resource_id, event, group_id)
    for t in self.targets:  # refused: the event goes to the queue for undelivered ones, if there is one
        dead = (t.get("DeadLetterConfig") or {}).get("Arn")
        if t.get("Arn") == arn and dead and takes(dead, "events.amazonaws.com", self.arn):
            _send(self, dead.split(":")[-1], event)


Rule._send_to_sqs_queue = to_queue
