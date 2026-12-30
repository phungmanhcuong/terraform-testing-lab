"""S3: buckets are encrypted by default, answers carry checksums, and a queue must allow the bucket to send."""
import base64, secrets
from datetime import datetime, timedelta, timezone
from email.utils import format_datetime
from xml.etree import ElementTree

from layer import ACCOUNT, BEFORE, Refuse, after, backend, before

BLOCKED = {"EncryptionType": ["SSE-C"]}  # since 2026, new buckets refuse keys that the program brings along
TABLE = []
for n in range(256):
    for _ in range(8):
        n = n >> 1 ^ (0x9A6C9329AC4BC9B5 if n & 1 else 0)
    TABLE.append(n)


def crc64nvme(data):
    crc = 0xFFFFFFFFFFFFFFFF
    for b in data:
        crc = TABLE[(crc ^ b) & 0xFF] ^ crc >> 8
    return base64.b64encode((crc ^ 0xFFFFFFFFFFFFFFFF).to_bytes(8, "big")).decode()


def bucket(call):
    return backend("s3").buckets.get(call.uri.get("Bucket"))


@after("s3", "CreateBucket")
def tags_and_arn(call):
    arn = "arn:aws:s3:::" + call.uri["Bucket"]
    call.answer["BucketArn"] = arn
    if call.body.strip():
        ns = "{http://s3.amazonaws.com/doc/2006-03-01/}"
        tags = [{"Key": t.findtext(ns + "Key"), "Value": t.findtext(ns + "Value") or ""} for t in ElementTree.fromstring(call.body).iter(ns + "Tag")]
        if tags:
            backend("s3").tagger.tag_resource(arn, tags)


@after("s3", "HeadBucket")
def head(call):
    call.answer.update(BucketArn="arn:aws:s3:::" + call.uri["Bucket"], AccessPointAlias=False)


@after("s3", "GetBucketAcl")
def no_names(call):
    call.answer["Owner"].pop("DisplayName", None)
    for g in call.answer.get("Grants", []):
        g["Grantee"].pop("DisplayName", None)


@after("s3", "GetBucketRequestPayment")
def payer(call):
    call.answer["Payer"] = call.answer.get("Payer") or "BucketOwner"


def default_encryption():
    return {"BucketKeyEnabled": False, "ApplyServerSideEncryptionByDefault": {"SSEAlgorithm": "AES256"}, "BlockedEncryptionTypes": BLOCKED}


@before("s3", "GetBucketEncryption")
def always_encrypted(call):
    b = bucket(call)
    if b is not None and not b.encryption:
        b.encryption = {"Rule": {"BucketKeyEnabled": "false", "ApplyServerSideEncryptionByDefault": {"SSEAlgorithm": "AES256"}}}


@after("s3", "GetBucketEncryption")
def blocked(call):
    for r in call.answer["ServerSideEncryptionConfiguration"]["Rules"]:
        r.setdefault("BlockedEncryptionTypes", BLOCKED)
        r["BucketKeyEnabled"] = bool(r.get("BucketKeyEnabled"))


def rule_of(b):
    rule = (b.encryption or {}).get("Rule") or {}
    rule = rule[0] if isinstance(rule, list) else rule
    return rule.get("ApplyServerSideEncryptionByDefault", {}), str(rule.get("BucketKeyEnabled", "")).lower() == "true"


def expiry(b, key, stored):
    """AWS tells with each file when a rule will delete it: at midnight after the last day."""
    for r in b.rules or []:
        prefix = r.prefix or (r.filter.prefix if r.filter else "") or ""
        if r.status == "Enabled" and r.expiration_days and key.startswith(prefix) and not (r.filter and (r.filter.tag_key or r.filter.and_filter)):
            day = stored.replace(tzinfo=timezone.utc) + timedelta(days=int(r.expiration_days) + 1)
            return f'expiry-date="{format_datetime(day.replace(hour=0, minute=0, second=0, microsecond=0), usegmt=True)}", rule-id="{r.id}"'


@after("s3", "PutObject", "GetObject", "HeadObject")
def encryption_and_checksum(call):
    b, key = bucket(call), call.uri["Key"]
    stored = backend("s3").get_object(b.name, key, version_id=call.params.get("versionId"))
    how, bucket_key = rule_of(b)
    call.answer.setdefault("ServerSideEncryption", how.get("SSEAlgorithm", "AES256"))
    if call.answer["ServerSideEncryption"] == "aws:kms":
        used = call.answer.get("SSEKMSKeyId") or how.get("KMSMasterKeyID")
        if used:
            call.answer["SSEKMSKeyId"] = arn_of(used)
        if call.operation == "PutObject":  # a file keeps what was valid when it was stored
            KEYED[b.name, key] = bucket_key
        if KEYED.get((b.name, key), bucket_key):
            call.answer["BucketKeyEnabled"] = True
        else:
            call.answer.pop("BucketKeyEnabled", None)
        if call.operation == "PutObject":  # with a KMS key it is not the checksum of the content any more
            ETAG[b.name, key] = f'"{secrets.token_hex(16)}"'
        call.answer["ETag"] = ETAG.get((b.name, key), call.answer.get("ETag"))
    asked = call.operation == "PutObject" or call.headers.get("x-amz-checksum-mode", "").upper() == "ENABLED"
    whole = "range" not in call.headers or call.status == 206 and len(stored.value) == len(call.answer.get("Body") or b"")
    for name in [k for k in call.answer if k.startswith("Checksum")]:
        call.answer.pop(name)
    if asked and whole:
        kind = "" if call.operation == "PutObject" else CHECKSUM.get((b.name, key), ("", ""))[0]
        kind = kind or next((k[15:].upper() for k in call.headers if k.startswith("x-amz-checksum-") and k[15:] not in ("mode", "algorithm", "type")), "")
        value = call.headers.get("x-amz-checksum-" + kind.lower()) or CHECKSUM.get((b.name, key), ("", ""))[1]
        if kind not in ("CRC32", "CRC32C", "SHA1", "SHA256") or not value:
            kind, value = "CRC64NVME", crc64nvme(stored.value)
        if call.operation == "PutObject":
            CHECKSUM[b.name, key] = kind, value
        call.answer.update({"Checksum" + kind: value, "ChecksumType": "FULL_OBJECT"})
    if (when := expiry(b, key, stored.last_modified)):
        call.answer["Expiration"] = when


CHECKSUM, ETAG, KEYED = {}, {}, {}


def arn_of(key):
    return key if key.startswith("arn:") else f"arn:aws:kms:us-east-1:{ACCOUNT}:{key if key.startswith('alias/') else 'key/' + key}"


@after("s3", "GetBucketReplication")
def replication(call):
    asked = bucket(call).replication.get("Rule", [])
    for r, a in zip(call.answer["ReplicationConfiguration"]["Rules"], asked):
        if a.get("DeleteMarkerReplication"):
            r["DeleteMarkerReplication"] = {"Status": a["DeleteMarkerReplication"]["Status"]}
        if not (a.get("Filter") or {}):
            r["Filter"] = {}


@before("s3", "DeleteBucket")
def really_empty(call):
    """Old versions and delete markers count too."""
    b = bucket(call)
    if b is None:
        return
    versions = sum(len(b.keys.getlist(k)) for k in b.keys)
    if versions:
        more = " You must delete all versions in the bucket." if b.versioning_status in ("Enabled", "Suspended") else ""
        raise Refuse("BucketNotEmpty", "The bucket you tried to delete is not empty" + ("." + more if more else ""), 409)


@after("s3", "ListObjectsV2")
def listed(call):
    for o in call.answer.get("Contents", []):
        o["ChecksumAlgorithm"], o["ChecksumType"] = [CHECKSUM.get((call.uri["Bucket"], o["Key"]), ("CRC64NVME",))[0]], "FULL_OBJECT"


@after("s3", "PutBucketLifecycleConfiguration", "GetBucketLifecycleConfiguration")
def smallest_size(call):
    call.answer.setdefault("TransitionDefaultMinimumObjectSize", "all_storage_classes_128K")


@after("s3", "PutBucketPolicy")
def no_content(call):
    call.status = 204


HERE = {"CreateBucket", "HeadBucket", "GetBucketLocation", "ListBuckets"}


def right_region(call):
    """A bucket only answers in its own region. A setting that is sent to another region is refused."""
    b = bucket(call)
    if b is not None and b.region_name != call.region:
        raise Refuse("PermanentRedirect", "The bucket you are attempting to access must be addressed using the specified endpoint. Please send all future requests to this endpoint.", 301)


from wire import service_model
for name in service_model("s3").operation_names:
    if name not in HERE and "{Bucket}" in service_model("s3").operation_model(name).http["requestUri"]:
        BEFORE["s3", name].insert(0, right_region)


@before("s3", "CreateBucket")
def only_once(call):
    """Creating a bucket again is an error. Only an empty request in us-east-1 is accepted, as in the first years of S3."""
    if bucket(call) is not None and (call.region != "us-east-1" or call.body.strip()):
        raise Refuse("BucketAlreadyOwnedByYou", "Your previous request to create the named bucket succeeded and you already own it.", 409)


@after("s3", "ListObjectVersions")
def versions(call):
    call.answer.setdefault("EncodingType", "url") if "encoding-type" in call.params else None
    for v in call.answer.get("Versions", []):
        v["ChecksumAlgorithm"], v["ChecksumType"] = [CHECKSUM.get((call.uri["Bucket"], v["Key"]), ("CRC64NVME",))[0]], "FULL_OBJECT"
    for v in call.answer.get("Versions", []) + call.answer.get("DeleteMarkers", []):
        (v.get("Owner") or {}).pop("DisplayName", None)


@after("s3", "DeleteObjects")
def quiet(call):
    if b"<Quiet>true</Quiet>" in call.body:
        call.answer.pop("Deleted", None)
