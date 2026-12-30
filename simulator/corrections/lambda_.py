"""Lambda: the role must exist and trust Lambda, a new function is Pending, and every change makes a new RevisionId."""
import uuid
from datetime import datetime

from layer import Refuse, after, before
from people import trusts

REVISION, RUNTIME = {}, {}


@before("lambda", "CreateFunction", "UpdateFunctionConfiguration")
def role(call):
    arn = call.params.get("Role")
    if arn and not trusts(arn, "lambda.amazonaws.com"):
        raise Refuse("InvalidParameterValueException", "The role defined for the function cannot be assumed by Lambda.", 400)


def runtime(name):
    """The version of the runtime: the same for all functions with this runtime."""
    import hashlib
    return RUNTIME.setdefault(name, hashlib.sha256(name.encode()).hexdigest())


def tidy(call, c, fresh=False, listed=False):
    key = (call.region, c["FunctionName"], c["Version"])
    if fresh or key not in REVISION:
        REVISION[key] = str(uuid.uuid4())
    c["RevisionId"] = REVISION[key]
    c.setdefault("LoggingConfig", {"LogFormat": "Text", "LogGroup": "/aws/lambda/" + c["FunctionName"]})
    when = datetime.fromisoformat(c["LastModified"][:26])
    c["LastModified"] = when.strftime("%Y-%m-%dT%H:%M:%S.") + f"{when.microsecond // 1000:03d}+0000"
    if not c.get("Layers"):
        c.pop("Layers", None)
    if listed:
        for k in ("State", "LastUpdateStatus"):
            c.pop(k, None)
    elif c.get("Runtime"):
        c["RuntimeVersionConfig"] = {"RuntimeVersionArn": f"arn:aws:lambda:{call.region}::runtime:{runtime(c['Runtime'])}"}


@after("lambda", "CreateFunction")
def created(call):
    tidy(call, call.answer, True)
    call.answer.update(State="Pending", StateReason="The function is being created.", StateReasonCode="Creating")


@after("lambda", "UpdateFunctionCode", "UpdateFunctionConfiguration")
def changed(call):
    tidy(call, call.answer, True)
    call.answer.update(LastUpdateStatus="InProgress", LastUpdateStatusReason="The function is being created.", LastUpdateStatusReasonCode="Creating")


@after("lambda", "PublishVersion", "GetFunctionConfiguration")
def shown(call):
    tidy(call, call.answer)


@after("lambda", "GetFunction")
def whole(call):
    tidy(call, call.answer["Configuration"])


@after("lambda", "ListVersionsByFunction")
def versions(call):
    for c in call.answer["Versions"]:
        tidy(call, c, listed=True)


@after("lambda", "GetFunctionCodeSigningConfig")
def unsigned(call):
    if not call.answer.get("CodeSigningConfigArn"):
        call.answer.clear()


@after("lambda", "GetAlias", "UpdateAlias", "DeleteAlias", "AddPermission")
def status(call):
    """Only the wrong HTTP status of moto: the answer is written again with the right one."""


@before("lambda", "CreateAlias", "UpdateAlias")
def shares(call):
    """A second version for a part of the requests must be a number, and another version than the first one."""
    p = call.params
    weights = (p.get("RoutingConfig") or {}).get("AdditionalVersionWeights") or {}
    if any(not k.isdigit() for k in weights):
        text = ", ".join(f"{k}={v}" for k, v in weights.items())
        raise Refuse("ValidationException", f"1 validation error detected: Value '{{{text}}}' at 'routingConfig.additionalVersionWeights' failed to satisfy constraint: Map keys must satisfy "
                     "constraint: [Member must have length less than or equal to 1024, Member must have length greater than or equal to 1, Member must satisfy regular expression pattern: [0-9]+]", 400)
    if any(not 0 <= float(v) <= 1 for v in weights.values()):
        text = ", ".join(f"{k}={float(v)}" for k, v in weights.items())
        raise Refuse("ValidationException", f"1 validation error detected: Value '{{{text}}}' at 'routingConfig.additionalVersionWeights' failed to satisfy constraint: Map value must satisfy "
                     "constraint: [Member must have value less than or equal to 1.0, Member must have value greater than or equal to 0.0, Member must not be null]", 400)
    first = p.get("FunctionVersion")
    if first in weights:
        raise Refuse("InvalidParameterValueException", f"Invalid function version {first}. Function version {first} is already included in routing configuration.", 400)
