"""IAM and STS: a policy may only name people and roles that exist, and the login of the program is a user."""
import json, random, string
from datetime import datetime, timezone
from urllib.parse import quote, unquote

from layer import ACCOUNT, Refuse, after, backend, before, instead
from people import ME, unknown

IDS, START = {}, datetime(2026, 1, 1, tzinfo=timezone.utc)


def fixed(kind, name):
    """IDs of AWS start with letters that tell what it is."""
    return IDS.setdefault((kind, name), kind + "".join(random.choices(string.ascii_uppercase + "234567", k=17)))


@instead("iam", "GetUser")
def user(call):
    name = call.params.get("UserName") or "terraform"
    if name == "terraform":
        return {"User": {"Path": "/", "UserName": name, "UserId": "AIDAJ2UCCR6DPCEXAMPLE", "Arn": ME, "CreateDate": START}}
    u = backend("iam").users.get(name)
    if u is None:
        raise Refuse("NoSuchEntity", f"The user with name {name} cannot be found.", 404)
    return {"User": {"Path": u.path, "UserName": name, "UserId": fixed("AIDA", name), "Arn": u.arn, "CreateDate": u.create_date}}


@instead("sts", "GetCallerIdentity")
def who(call):
    return {"UserId": "AIDAJ2UCCR6DPCEXAMPLE", "Account": ACCOUNT, "Arn": ME}


@before("iam", "CreateRole", "UpdateAssumeRolePolicy")
def principals(call):
    text = call.params.get("AssumeRolePolicyDocument") or call.params.get("PolicyDocument")
    try:
        who = unknown(json.loads(text))
    except ValueError:
        return  # moto refuses it
    if who:
        raise Refuse("MalformedPolicyDocument", f'Invalid principal in policy: "AWS":"{who}"', 400)


@before("iam", "CreateRole")
def limit(call):
    arn = call.params.get("PermissionsBoundary", "")
    if arn.startswith(f"arn:aws:iam::{ACCOUNT}:") and arn not in backend("iam").managed_policies:
        raise Refuse("NoSuchEntity", f"Scope ARN: {arn} does not exist or is not attachable.", 404)


def role(r, whole):
    text = r.get("AssumeRolePolicyDocument")
    if whole and text:  # the bare number of an account is stored as its root
        d = json.loads(unquote(text)) if isinstance(text, str) else text
        for s in d.get("Statement", []) if isinstance(d.get("Statement"), list) else []:
            p = s.get("Principal")
            if isinstance(p, dict) and "AWS" in p:
                full = [f"arn:aws:iam::{x}:root" if x.isdigit() else x for x in ([p["AWS"]] if isinstance(p["AWS"], str) else p["AWS"])]
                p["AWS"] = full[0] if len(full) == 1 else full
        r["AssumeRolePolicyDocument"] = quote(json.dumps(d)) if isinstance(text, str) else d
    b = r.get("PermissionsBoundary")
    if b:
        b["PermissionsBoundaryType"] = "Policy"
    if whole:
        r["MaxSigninSessionDuration"] = r.get("MaxSessionDuration", 3600)
    else:
        for k in ("MaxSessionDuration", "RoleLastUsed"):
            r.pop(k, None)


@after("iam", "CreateRole")
def new_role(call):
    role(call.answer["Role"], False)


@after("iam", "GetRole")
def one_role(call):
    role(call.answer["Role"], True)


@after("iam", "CreateInstanceProfile", "GetInstanceProfile")
def profile(call):
    p = call.answer["InstanceProfile"]
    p["InstanceProfileId"] = fixed("AIPA", p["InstanceProfileName"])
    for r in p.get("Roles", []):
        role(r, False)
        r.pop("Tags", None)


@after("iam", "ListInstanceProfilesForRole")
def profiles(call):
    for p in call.answer["InstanceProfiles"]:
        p["InstanceProfileId"] = fixed("AIPA", p["InstanceProfileName"])
        for r in p.get("Roles", []):
            role(r, False)
            r.pop("Tags", None)


@after("iam", "CreatePolicy", "GetPolicy")
def policy(call):
    p = call.answer["Policy"]
    p["PolicyId"] = fixed("ANPA", p["PolicyName"])
    p["PermissionsBoundaryUsageCount"] = sum(r.permissions_boundary_arn == p["Arn"] for r in backend("iam").roles.values())


@after("iam", "ListPolicyVersions")
def versions(call):
    for v in call.answer["Versions"]:
        v.pop("Document", None)
