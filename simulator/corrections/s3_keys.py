"""S3 with a KMS key: storing and reading a file needs the key, and the rights to use it."""
from corrections.kms import use
from corrections.s3 import bucket, rule_of
from layer import backend, before


@before("s3", "PutObject")
def store(call):
    b = bucket(call)
    if b is None:
        return
    how, bucket_key = rule_of(b)
    name = call.headers.get("x-amz-server-side-encryption-aws-kms-key-id") or how.get("KMSMasterKeyID")
    if (call.headers.get("x-amz-server-side-encryption") or how.get("SSEAlgorithm")) == "aws:kms" and name:
        arn = f"arn:aws:s3:::{b.name}"
        use("s3", "kms:GenerateDataKey", name, {"aws:s3:arn": arn if bucket_key else f"{arn}/{call.uri['Key']}"}, b.region_name)


@before("s3", "GetObject")
def load(call):
    b = bucket(call)
    f = b and backend("s3").get_object(b.name, call.uri["Key"], version_id=call.params.get("versionId"))
    if f and getattr(f, "encryption", None) == "aws:kms" and f.kms_key_id:
        use("s3", "kms:Decrypt", f.kms_key_id, {"aws:s3:arn": f"arn:aws:s3:::{b.name}"}, b.region_name)
