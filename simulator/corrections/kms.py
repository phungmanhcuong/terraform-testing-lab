"""KMS: the policy of a key is enforced. A key that is off or deleted stops everything that is encrypted with it."""
import json, random, re, secrets, string, uuid
from datetime import timedelta

import moto.kms.models as kms_models
from moto.kms.responses import KmsResponse

from layer import ACCOUNT, Refuse, after, backend, before
from people import ME, decide, unknown

_check = KmsResponse._validate_cmk_id


def check(self, key_id):
    """Moto expects hyphens in the ID of a multi-region key. AWS writes mrk- and 32 characters."""
    if re.fullmatch(r"mrk-[0-9a-f]{32}", key_id) and key_id in self.kms_backend.keys:
        return
    _check(self, key_id)


KmsResponse._validate_cmk_id = check
ROOT = f"arn:aws:iam::{ACCOUNT}:root"
MATERIAL = {}
kms_models.generate_key_id = lambda multi_region=False: "mrk-" + uuid.uuid4().hex if multi_region else str(uuid.uuid4())
OPEN = {"CreateKey", "ListAliases", "ListKeys", "GenerateRandom"}


def find(kms, name):
    """The key behind an ID, an ARN or an alias."""
    name = name.split(":", 5)[-1] if name.startswith("arn:") else name
    if name.startswith("alias/"):
        return next((k for k in kms.keys.values() if name in k.aliases), None)
    return kms.keys.get(name.removeprefix("key/"))


def refusal(action, arn, region):
    help_ = "".join(random.choices(string.ascii_lowercase + string.digits, k=25))
    return (f"User: {ME} is not authorized to perform: {action} on resource: {arn} because no resource-based policy allows the {action} action. "
            f"Go to https://{region}.console.aws.amazon.com/iam/home?region={region}#/authorization-details/{help_} for complete details, "
            f"or call the GetRequestAuthorizationDetails API with the following authorization id: {help_}")


def allowed(key, action, context):
    """The login of the test is an administrator of the account, so a policy that trusts the account is enough."""
    if key.key_manager == "AWS":
        return True
    return decide(json.loads(key.policy), [ME, ROOT, ACCOUNT], action, key.arn, context) == "Allow"


@before("kms", "CreateKey", "PutKeyPolicy")
def policy(call):
    text = call.params.get("Policy")
    if not text:
        return
    p = json.loads(text)
    if unknown(p):
        raise Refuse("MalformedPolicyDocumentException", "Policy contains a statement with one or more invalid principals.")
    if not call.params.get("BypassPolicyLockoutSafetyCheck") and decide(p, [ME, ROOT, ACCOUNT], "kms:PutKeyPolicy", "*", {}) != "Allow":
        raise Refuse("MalformedPolicyDocumentException", "The new key policy will not allow you to update the key policy in the future.")


WORK = {"Encrypt", "Decrypt", "GenerateDataKey", "GenerateDataKeyWithoutPlaintext", "ReEncrypt", "Sign", "Verify", "GenerateMac", "VerifyMac"}


def enforce(call):
    p, kms = call.params, call.state()
    if call.operation in ("CreateAlias", "UpdateAlias") and "alias/" in p.get("TargetKeyId", ""):
        raise Refuse("ValidationException", "Aliases must refer to keys. Not aliases")
    name = p.get("KeyId") or p.get("TargetKeyId") or p.get("AliasName")
    if call.operation in ("Decrypt", "ReEncrypt"):
        import base64
        name = base64.b64decode(p["CiphertextBlob"])[:36].decode(errors="replace")
    key = find(kms, name) if name else None
    if key is None:
        return
    context = {"kms:encryptioncontext:" + k.lower(): v for k, v in (p.get("EncryptionContext") or {}).items()}
    if not allowed(key, "kms:" + call.operation, context):
        raise Refuse("AccessDeniedException", refusal("kms:" + call.operation, key.arn, call.region))
    if call.operation in WORK and key.key_state == "PendingDeletion":
        raise Refuse("KMSInvalidStateException", f"{key.arn} is pending deletion.")
    if call.operation in WORK and key.key_state == "Disabled":
        raise Refuse("DisabledException", f"{key.arn} is disabled.")


from wire import service_model
for name in service_model("kms").operation_names:
    if name not in OPEN:
        before("kms", name)(enforce)


def material(key):
    return MATERIAL.setdefault(key, secrets.token_hex(32))


@after("kms", "CreateKey", "DescribeKey")
def details(call):
    k = call.answer["KeyMetadata"]
    k["MultiRegion"] = bool(k.get("MultiRegion"))
    if k.get("KeySpec") == "SYMMETRIC_DEFAULT" and k.get("Origin") == "AWS_KMS":
        k["CurrentKeyMaterialId"] = material(k["KeyId"])


@after("kms", "Encrypt", "Decrypt")
def algorithm(call):
    call.answer.setdefault("EncryptionAlgorithm", call.params.get("EncryptionAlgorithm", "SYMMETRIC_DEFAULT"))
    if call.operation == "Decrypt":
        call.answer["KeyMaterialId"] = material(call.answer["KeyId"].split("/")[-1])


@after("kms", "GetKeyPolicy")
def shorter(call):
    """AWS writes lists with one entry as a single value."""
    call.answer["PolicyName"] = "default"
    p = json.loads(call.answer["Policy"])
    one = lambda v: v[0] if isinstance(v, list) and len(v) == 1 else v
    for s in p.get("Statement", []):
        for k in ("Action", "Resource"):
            if k in s:
                s[k] = one(s[k])
        if isinstance(s.get("Principal"), dict):
            s["Principal"] = {k: one(v) for k, v in s["Principal"].items()}
        for test in s.get("Condition", {}).values():
            for k in test:
                test[k] = one(test[k])
    call.answer["Policy"] = json.dumps(p, indent=2)


@after("kms", "GetKeyRotationStatus")
def rotation(call):
    key = find(call.state(), call.params["KeyId"])
    call.answer["KeyId"] = key.arn
    if call.answer["KeyRotationEnabled"]:
        days = call.answer.setdefault("RotationPeriodInDays", 365)
        call.answer["NextRotationDate"] = key.creation_date + timedelta(days=days)
    else:
        call.answer.pop("RotationPeriodInDays", None)


@after("kms", "ListAliases")
def dates(call):
    """Moto shows the names of all AWS keys. AWS shows them after their first use only."""
    aliases = [a for a in call.answer["Aliases"] if a.get("TargetKeyId") and (not a["AliasName"].startswith("alias/aws/"))]
    for a in aliases:
        key = call.state().keys.get(a["TargetKeyId"])
        made = getattr(key.aliases.get(a["AliasName"]), "creation_date", None) if key and isinstance(key.aliases, dict) else None
        a.setdefault("CreationDate", made or key.creation_date)
        a.setdefault("LastUpdatedDate", a["CreationDate"])
    call.answer["Aliases"] = aliases


@after("kms", "ScheduleKeyDeletion")
def deletion(call):
    call.answer.update(KeyState="PendingDeletion", PendingWindowInDays=int(call.params.get("PendingWindowInDays", 30)))
    key = find(call.state(), call.params["KeyId"])
    call.answer["KeyId"] = key.arn


# -- other services that work with a key
def use(service, action, name, context, region="us-east-1"):
    """Raises what the user of S3 or another service sees if the key cannot be used."""
    key = find(backend("kms", region), name)
    if key is None:
        raise Refuse("KMS.NotFoundException", f"Key '{name}' does not exist", 400)
    if not allowed(key, action, {"kms:viaservice": f"{service}.{region}.amazonaws.com", **{"kms:encryptioncontext:" + k: v for k, v in context.items()}}):
        raise Refuse("AccessDenied", refusal(action, key.arn, region), 403)
    if key.key_state == "Disabled":
        raise Refuse("KMS.DisabledException", f"{key.arn} is disabled.", 400)
    if key.key_state == "PendingDeletion":
        raise Refuse("KMS.KMSInvalidStateException", f"{key.arn} is pending deletion.", 400)
    return key
