"""Reads requests and answers of AWS: which operation is it, what was asked, what was answered. Used by the simulator and by the comparison."""

import functools
import re
from urllib.parse import parse_qsl, unquote, urlsplit

import botocore.parsers
import botocore.session
from botocore.awsrequest import HeadersDict  # finds ETag, etag and Etag

SESSION = botocore.session.get_session()
NAMES = {
    "monitoring": "cloudwatch",
    "elasticloadbalancing": "elbv2",
    "states": "stepfunctions",
}  # name in the signature: name in boto3


@functools.lru_cache(None)
def service_model(service, control=False):
    return SESSION.get_service_model("s3control" if control else NAMES.get(service, service))


@functools.lru_cache(None)
def rest_rules(m):
    out = []
    for name in m.operation_names:
        http = m.operation_model(name).http
        uri, _, query = http["requestUri"].partition("?")
        uri = uri.rstrip("/")  # some programs leave it out
        rule = "".join(
            re.escape(p)
            if not p.startswith("{")
            else f"(?P<{p.strip('{}+').replace('-', '_')}>.+)"
            if p.endswith("+}")
            else f"(?P<{p.strip('{}').replace('-', '_')}>[^/]+)"
            for p in re.split(r"(\{[^}]+\})", uri)
        )
        shape = m.operation_model(
            name
        ).input_shape  # AbortMultipartUpload looks like DeleteObject, but always has an uploadId
        must = (
            {
                shape.members[x].serialization.get("name", x)
                for x in shape.required_members
                if shape.members[x].serialization.get("location") == "querystring"
            }
            if shape
            else set()
        )
        out.append(
            (
                name,
                http["method"],
                re.compile("^" + rule + "/?$"),
                dict(parse_qsl(query, keep_blank_values=True)),
                uri.count("{"),
                must,
            )
        )
    return out


def identify(service, method, path, headers, body):
    """(service model, operation name, values from the path). headers in small letters."""
    if service == "apigateway" and path.startswith("/v2/"):  # HTTP and WebSocket APIs sign with the name of REST APIs
        service = "apigatewayv2"
    m = service_model(service, path.startswith("/v20180820/"))
    if "x-amz-target" in headers:
        return m, headers["x-amz-target"].split(".")[-1], {}
    if path.startswith("/service/"):
        return m, path.split("/")[-1], {}
    if body.startswith(b"Action=") or b"&Action=" in body:
        return m, dict(parse_qsl(body.decode()))["Action"], {}
    url = urlsplit(path)
    query = dict(parse_qsl(url.query, keep_blank_values=True))
    fits = []
    for name, verb, rule, q, holes, must in rest_rules(m):
        found = verb == method and rule.match(url.path)
        if found and must <= set(query) and all(k in query and v in ("", query[k]) for k, v in q.items()):
            fits.append(
                (query.get("x-id") == name, len(q), -holes, name, {k: unquote(v) for k, v in found.groupdict().items()})
            )
    if not fits:
        return m, f"{method} {url.path}", {}
    top = max(f[:3] for f in fits)
    best = {f[3]: f[4] for f in fits if f[:3] == top}
    if "CopyObject" in best and "PutObject" in best:
        name = "CopyObject" if "x-amz-copy-source" in headers else "PutObject"
    elif "list-type" in query:
        name = next((n for n in best if n.endswith("V2")), min(best))
    elif "PutBucketLifecycleConfiguration" in best:
        name = "PutBucketLifecycleConfiguration"
    else:
        name = min((n for n in best if not n.endswith("V2")), default=min(best))
    return m, name, best[name]


def protocol(m, path, headers):
    """Some services speak two or three: Terraform takes the first, boto3 often another."""
    spoken = m.metadata.get("protocols") or [m.metadata["protocol"]]
    if "smithy-rpc-v2-cbor" in spoken:
        if path.startswith("/service/"):
            return "smithy-rpc-v2-cbor"
        others = [p for p in spoken if p != "smithy-rpc-v2-cbor"]
        return "json" if "x-amz-target" in headers and "json" in others else others[-1]
    return m.metadata["protocol"]


def parse_answer(m, name, proto, status, headers, body):
    """The answer as the AWS SDK sees it. An error is {"Error": {"Code", "Message"}}."""
    shape = m.operation_model(name).output_shape
    try:
        out = botocore.parsers.create_parser(proto).parse(
            {"status_code": status, "headers": HeadersDict(headers), "body": body}, shape
        )
    except Exception as e:  # an answer that the SDK cannot read is an answer too
        return {"Error": {"Code": "NOT READABLE", "Message": type(e).__name__}}
    out.pop("ResponseMetadata", None)
    if status >= 300:
        e = out.get("Error", {})
        return {"Error": {"Code": e.get("Code", ""), "Message": e.get("Message", "")}}
    out.pop("Error", None)
    if shape is not None and "Body" in shape.members and shape.serialization.get("payload") == "Body":
        out["Body"] = body
    return out
