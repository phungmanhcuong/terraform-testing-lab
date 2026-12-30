import base64, boto3, json, sys
from botocore.exceptions import ClientError
step, q = sys.argv[1], json.load(sys.stdin)
kms, s3, ssm = boto3.client("kms"), boto3.client("s3"), boto3.client("ssm")
app = {"app": "shop-data"}


def attempt(what):
    try:
        return what()
    except ClientError as e:
        code = e.response["Error"]["Code"]  # the key policy refuses first; without it, the text does not open
        return "refused" if code in ("AccessDeniedException", "InvalidCiphertextException") else code


def decrypt(context):
    blob = base64.b64decode(ssm.get_parameter(Name="/probe/text")["Parameter"]["Value"])
    return kms.decrypt(CiphertextBlob=blob, EncryptionContext=context)["Plaintext"].decode()


def read_file():
    """The simulator stores files without encryption, so the probe also asks for the key of the file."""
    r = s3.get_object(Bucket=q["bucket"], Key="file")
    state = kms.describe_key(KeyId=r["SSEKMSKeyId"])["KeyMetadata"]["KeyState"]
    return r["Body"].read().decode() if state == "Enabled" else "key is " + state


if step == "write":
    blob = kms.encrypt(KeyId=q["alias"], Plaintext=b"secret", EncryptionContext=app)["CiphertextBlob"]
    ssm.put_parameter(Name="/probe/text", Value=base64.b64encode(blob).decode(), Type="String", Overwrite=True)
    s3.put_object(Bucket=q["bucket"], Key="file", Body=b"secret")
    found = {"ok": "yes"}
elif step == "read":
    found = {"text": attempt(lambda: decrypt(app)), "other_app": attempt(lambda: decrypt({"app": "other"})), "file": attempt(read_file)}
else:
    k = kms.describe_key(KeyId=q["alias"])["KeyMetadata"]
    r = attempt(lambda: kms.get_key_rotation_status(KeyId=k["KeyId"]))
    on = isinstance(r, dict) and r["KeyRotationEnabled"]
    s3.put_object(Bucket=q["bucket"], Key="new", Body=b"secret")
    used = s3.head_object(Bucket=q["bucket"], Key="new").get("SSEKMSKeyId", "no key")
    found = {
        "state": f"{k['KeyState']}, " + ("encrypts" if k["KeyUsage"] == "ENCRYPT_DECRYPT" else "signs"),
        "renewed": f"every {r.get('RotationPeriodInDays', 365)} days" if on else "never",
        "new_file": "our key" if used == k["Arn"] else "another key",
    }
print(json.dumps(found))
