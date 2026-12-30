"""Who exists in the simulated account, and what a role may do. AWS checks this in many services, moto in none."""
import fnmatch, json, re

from layer import ACCOUNT, backend

ME = f"arn:aws:iam::{ACCOUNT}:user/terraform"  # the login of the program that asks
EXAMPLES = {"111122223333", "123456789012", "444455556666", "777788889999", "999988887777", "012345678901"} - {ACCOUNT}  # numbers of the AWS documentation: nobody has them


def listed(x):
    return x if isinstance(x, list) else [x]


def role(arn):
    m = re.fullmatch(rf"arn:aws:iam::{ACCOUNT}:role/(.+)", arn or "")
    if m:
        return next((r for r in backend("iam").roles.values() if r.arn == arn), None)


def exists(principal):
    """Is there such a person or role? Of other accounts AWS knows it, we only know that example numbers have nobody."""
    if principal == "*" or re.fullmatch(r"\d{12}", principal) or re.fullmatch(r"arn:aws:iam::\d{12}:root", principal):
        return (re.search(r"\d{12}", principal) or [None])[0] not in EXAMPLES
    m = re.fullmatch(r"arn:aws:(?:iam|sts)::(\d{12}):(user|role|assumed-role)/(.+)", principal)
    if not m:
        return bool(re.fullmatch(r"(AIDA|AROA)[A-Z0-9]{12,}", principal))
    if m[1] != ACCOUNT:
        return m[1] not in EXAMPLES
    if principal == ME:
        return True
    iam = backend("iam")
    if m[2] == "role":
        return role(principal) is not None
    return m[2] == "assumed-role" or any(u.arn == principal for u in iam.users.values())


def unknown(policy):
    """The first person or role in a policy that does not exist."""
    for s in listed(policy.get("Statement", [])):
        p = s.get("Principal")
        if isinstance(p, dict):
            for x in listed(p.get("AWS", [])):
                if not exists(x):
                    return x


def trusts(arn, service):
    """Can this AWS service work with the role?"""
    r = role(arn)
    if r is None:
        return False
    for s in listed(json.loads(r.assume_role_policy_document)["Statement"]):
        p = s.get("Principal", {})
        if s["Effect"] == "Allow" and isinstance(p, dict) and service in listed(p.get("Service", [])) and "sts:AssumeRole" in listed(s["Action"]):
            return True
    return False


def fits(patterns, value, small=False):
    return any(fnmatch.fnmatchcase(value.lower() if small else value, (p.lower() if small else p).replace("[", "[[]")) for p in listed(patterns))


def conditions_hold(statement, context):
    """Compares the usual kinds of conditions. context: small letters."""
    for test, wanted in statement.get("Condition", {}).items():
        kind = re.sub(r"^(ForAnyValue|ForAllValues):|IfExists$", "", test)
        for key, values in wanted.items():
            have = context.get(key.lower())
            if have is None:
                if test.endswith("IfExists") or "Not" in kind or kind == "Null" and str(listed(values)[0]).lower() == "true":
                    continue
                return False
            values = [str(v) for v in listed(values)]
            if kind in ("StringLike", "ArnLike", "ArnEquals"):
                good = fits(values, have)
            elif kind in ("StringNotLike", "ArnNotLike", "ArnNotEquals"):
                good = not fits(values, have)
            elif kind == "StringNotEquals":
                good = have not in values
            elif kind in ("StringEqualsIgnoreCase", "Bool"):
                good = have.lower() in [v.lower() for v in values]
            else:
                good = have in values
            if not good:
                return False
    return True


def decide(policy, principals, action, resource, context):
    """'Allow', 'Deny' or None for one policy. principals: all names of the one who asks, or None for a policy of a role."""
    found = None
    for s in listed(policy.get("Statement", [])):
        if principals is not None:
            p = s.get("Principal", {})
            names = ["*"] if p == "*" else [x for v in p.values() for x in listed(v)] if isinstance(p, dict) else []
            if "*" not in names and not set(names) & set(principals):
                continue
        if "Action" in s and not fits(s["Action"], action, True) or "NotAction" in s and fits(s["NotAction"], action, True):
            continue
        if "Resource" in s and not fits(s["Resource"], resource) or "NotResource" in s and fits(s["NotResource"], resource):
            continue
        if not conditions_hold(s, context):
            continue
        if s["Effect"] == "Deny":
            return "Deny"
        found = "Allow"
    return found


def role_may(arn, action, resource, context=None):
    """Do the policies of the role allow this?"""
    r, iam = role(arn), backend("iam")
    if r is None:
        return False
    texts = list(r.policies.values()) + [p.document for p in r.managed_policies.values()]
    answers = [decide(json.loads(t), None, action, resource, context or {}) for t in texts]
    return "Deny" not in answers and "Allow" in answers
