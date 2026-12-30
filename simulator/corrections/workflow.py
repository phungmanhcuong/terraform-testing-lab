"""Step Functions: definitions are checked, and an execution tells how it ended."""
import json, random, re, string, time, zlib
from email.utils import format_datetime
from datetime import datetime, timezone

from botocore.exceptions import ClientError
from moto.stepfunctions.parser.asl.component.common.error_name.states_error_name import StatesErrorName
from moto.stepfunctions.parser.asl.component.common.error_name.states_error_name_type import StatesErrorNameType
from moto.stepfunctions.parser.asl.component.state.exec.state_task.service.state_task_service_dynamodb import StateTaskServiceDynamoDB

from moto.stepfunctions.parser.models import stepfunctions_parser_backends as running

from layer import ACCOUNT, after, before, instead
from people import role_may, trusts

_task = StateTaskServiceDynamoDB._eval_service_task


def number():
    return "".join(random.choices(string.ascii_uppercase + string.digits, k=52))


def task(self, env, resource_runtime_part, normalised_parameters, state_credentials):
    """The answer of DynamoDB inside a workflow also holds the details of the request."""
    arn = getattr(state_credentials, "role_arn", None) or env.aws_execution_details.role_arn
    if not trusts(arn, "states.amazonaws.com"):
        raise NotTrusted(f"The principal states.amazonaws.com is not authorized to assume the provided role. (role: {arn})")
    action = "".join(w.capitalize() for w in self._get_boto_service_action().split("_"))
    table = f"arn:aws:dynamodb:{resource_runtime_part.region}:{ACCOUNT}:table/{normalised_parameters.get('TableName')}"
    if not role_may(arn, "dynamodb:" + action, table):
        who = f"arn:aws:sts::{ACCOUNT}:assumed-role/{arn.split('/')[-1]}/{number()[:32]}"
        text = f"User: {who} is not authorized to perform: dynamodb:{action} on resource: {table} because no identity-based policy allows the dynamodb:{action} action"
        raise ClientError({"Error": {"Code": "AccessDeniedException", "Message": text}, "ResponseMetadata": {"HTTPStatusCode": 400, "RequestId": number()}}, action)
    _task(self, env, resource_runtime_part, normalised_parameters, state_credentials)
    answer = env.stack[-1]
    request = number()
    body = json.dumps({k: v for k, v in answer.items()}, separators=(",", ":"), default=str)
    head = {"Server": "Server", "x-amzn-requestid": request, "Connection": "keep-alive", "x-amz-crc32": str(zlib.crc32(body.encode())), "Content-Length": str(len(body)),
            "Date": format_datetime(datetime.now(timezone.utc), usegmt=True), "Content-Type": "application/x-amz-json-1.0"}
    answer["SdkHttpMetadata"] = {"AllHttpHeaders": {k: [v] for k, v in head.items()}, "HttpHeaders": head, "HttpStatusCode": 200}
    answer["SdkResponseMetadata"] = {"RequestId": request}


class NotTrusted(Exception):
    pass


_from_error = StateTaskServiceDynamoDB._from_error


def failure(self, env, ex):
    """A role that cannot be used is a general failure of the step, not one of DynamoDB."""
    event = _from_error(self, env, ex)
    if isinstance(ex, NotTrusted):
        event.error_name = StatesErrorName(typ=StatesErrorNameType.StatesTaskFailed)
        event.event_details["taskFailedEventDetails"].update(error="States.TaskFailed", cause=str(ex))
    return event


_cause = StateTaskServiceDynamoDB._error_cause_from_client_error


def cause(client_error):
    error, text = _cause(client_error)
    return error, re.sub(r"(?<=Request ID: )[^;]+", number(), text)


StateTaskServiceDynamoDB._eval_service_task, StateTaskServiceDynamoDB._from_error = task, failure
StateTaskServiceDynamoDB._error_cause_from_client_error = staticmethod(cause)


def execution(call):
    arn = call.params["executionArn"]
    return next((e for m in running[ACCOUNT][call.region].state_machines for e in m.executions if e.execution_arn == arn), None)


def status(e):
    return getattr(e.status, "value", e.status)


@before("stepfunctions", "DescribeExecution")
def let_it_finish(call):
    """Steps of a simulated workflow take milliseconds, so the question waits for the end."""
    e, end = execution(call), time.time() + 5
    while e is not None and status(e) == "RUNNING" and time.time() < end:
        time.sleep(0.02)


@after("stepfunctions", "DescribeExecution")
def how_it_ended(call):
    a, e = call.answer, execution(call)
    a["inputDetails"], a["redriveCount"] = {"included": True}, 0
    how = a["status"]
    if how == "SUCCEEDED":
        a["outputDetails"] = {"included": True}
    if how in ("SUCCEEDED", "RUNNING"):
        a.update(redriveStatus="NOT_REDRIVABLE", redriveStatusReason=f"Execution is {how} and cannot be redriven")
    else:
        a["redriveStatus"] = "REDRIVABLE"
        for k, v in (("error", e.error), ("cause", e.cause)):
            if v:
                a[k] = v


@instead("stepfunctions", "ListStateMachineVersions")
def versions(call):
    return {"stateMachineVersions": []}


def look(states, start, at, found, whole):
    """The mistakes that the validator of AWS reported in results/aws-cli/workflow.txt, and wrong ways between steps."""
    error = lambda code, message, place: found.append({"severity": "ERROR", "code": code, "message": message, "location": place})
    if start not in states:
        error("MISSING_TRANSITION_TARGET", f"Missing 'Next' target: {start}", f"{at}/StartAt")
    reached, todo = set(), [start]
    for name, s in states.items():
        place = f"{at}/States/{name}"
        ways = [(s["Next"], "Next")] if "Next" in s else []
        ways += [(c["Next"], f"Catch[{i}]/Next") for i, c in enumerate(s.get("Catch", [])) if "Next" in c]
        ways += [(c["Next"], f"Choices[{i}]/Next") for i, c in enumerate(s.get("Choices", [])) if "Next" in c]
        ways += [(s["Default"], "Default")] if "Default" in s else []
        for target, where in ways:
            if target not in states:
                error("MISSING_TRANSITION_TARGET", f"Missing '{where.split('/')[-1]}' target: {target}", f"{place}/{where}")
        if s.get("Type") not in ("Choice", "Succeed", "Fail") and not ("Next" in s) ^ bool(s.get("End")):
            error("SCHEMA_VALIDATION_FAILED", "Expected one of 'Next' or 'End'", place)
        for i, b in enumerate(s.get("Branches", [])):
            look(b.get("States", {}), b.get("StartAt"), f"{place}/Branches[{i}]", found, whole)
        inner = s.get("ItemProcessor") or s.get("Iterator")
        if inner:
            look(inner.get("States", {}), inner.get("StartAt"), f"{place}/ItemProcessor", found, whole)
    while todo:
        x = todo.pop()
        if x in reached or x not in states:
            continue
        reached.add(x)
        s = states[x]
        todo += [w for w in [s.get("Next"), s.get("Default"), *(c.get("Next") for c in [*s.get("Catch", []), *s.get("Choices", [])])] if w]
    for name in states:
        if name not in reached:
            found.append({"severity": "ERROR", "code": "MISSING_TRANSITION_TARGET", "message": f"State \"{name}\" is not reachable.", "location": f"{at}/States/{name}"})


@instead("stepfunctions", "ValidateStateMachineDefinition")
def validate(call):
    found = []
    try:
        d = json.loads(call.params["definition"])
        look(d.get("States", {}), d.get("StartAt"), "", found, d)
    except ValueError as e:
        found.append({"severity": "ERROR", "code": "INVALID_JSON_DESCRIPTION", "message": str(e), "location": "/"})
    return {"result": "FAIL" if any(x["severity"] == "ERROR" for x in found) else "OK", "diagnostics": found, "truncated": False}
