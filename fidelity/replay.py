"""Sends recorded requests to a simulator and compares each answer with the recorded answer of real AWS.

What is compared: the HTTP status, the error code and message, and every value that the AWS SDK (botocore) finds in the answer.
How values are compared, see same() and README.md. Nothing is left out silently: skipped answers are counted.
"""
import base64, datetime, json, re
from collections import Counter, defaultdict
from urllib.parse import unquote

import sys
from pathlib import Path

import cbor2, urllib3

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "simulator"))
import wire

POOL = urllib3.PoolManager(retries=False, timeout=60)

# Values that AWS makes up. They must have the same form, and the same one must stay the same one.
ID = re.compile(r"""(?P<uuid>[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})
  |(?P<time>\d{4}-\d\d-\d\d[T ]\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:?\d\d)?)
  |(?P<date>\b(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun),\s\d\d\s\w{3}\s\d{4}\s\d\d:\d\d:\d\d\sGMT)
  |(?P<request>\b[A-Z0-9]{52}\b)
  |(?P<aws>\b(?:[a-z]{1,10}-){1,3}(?:[0-9a-f]{17}|[0-9a-f]{8})\b)
  |(?P<ecs>(?<=/)\d{16,20}\b)
  |(?P<mrk>\bmrk-[0-9a-f]{32}\b)
  |(?P<hex>(?<![0-9a-zA-Z])(?:[0-9a-f]{64}|[0-9a-f]{40}|[0-9a-f]{36}|[0-9a-f]{32}|[0-9a-f]{16,17})(?![0-9a-zA-Z]))
  |(?P<who>\b(?:AROA|AIDA|AIPA|ANPA|AKIA|ASIA|ANVA)[A-Z0-9]{12,17}\b)
  |(?P<cf>\bE[A-Z0-9]{12,13}\b)
  |(?P<help>(?<=authorization-details/)[a-z0-9]{20,}|(?<=authorization\sid:\s)[a-z0-9]{20,})
  |(?P<zone>\b[a-z]{3,4}\d-az\d\b)
  |(?P<mac>\b(?:[0-9a-f]{2}:){5}[0-9a-f]{2}\b)
  |(?P<cfname>\bd[a-z0-9]{12,13}(?=\.cloudfront\.net))
  |(?P<lb>(?<=-)\d{8,10}(?=\.[a-z0-9-]+\.elb\.))
  |(?P<ipname>\bip-\d{1,3}-\d{1,3}-\d{1,3}-\d{1,3}\b)
  |(?P<serial>\b(?:[0-9a-f]{2}:){14,19}[0-9a-f]{2}\b)
  |(?P<ip>\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b(?!/))""", re.X)
# Fields whose text means nothing to a program: only "is there, and has the same type" is compared.
OPAQUE = {"currentServiceDeployment", "Signature", "RequesterId", "ReceiptHandle", "NextToken", "nextToken", "Marker", "NextMarker", "SequenceNumber", "CiphertextBlob", "VersionId", "DeleteMarkerVersionId",
          "RevisionId", "requestId", "RequestId", "HostId", "ETag", "CallerReference", "eTag", "sequencer", "versionId", "x-amz-request-id",
          "x-amz-id-2", "Location", "executionArn", "creationToken", "IdempotencyToken", "SequencerToken", "taggedResourcesNextToken"}
OPAQUE_FOR = {("s3", "ETag"): False}  # the ETag of a file is its checksum, so there it is compared
TIME = re.compile(r"(Date|Time|Timestamp|At|_time|Modified|Since|LastUpdate|LastModified|LastChange|LastUpdated)$")
KEYS = ("Key", "key", "Name", "name", "Id", "ID", "id", "Sid", "AttributeName", "GroupId", "SubnetId", "InstanceId", "TargetId", "AlarmName", "Arn", "Endpoint",
        "SecurityGroupRuleId", "ParameterName", "IndexName", "RegionName", "DeviceName", "Port", "FunctionArn", "ZoneName")


def lower(headers):
    return {k.lower(): v for k, v in headers.items()}


def raw(part):
    return base64.b64decode(part["base64"]) if "base64" in part else part.get("text", "").encode()


def operation(r):
    """The name of the AWS operation of a recorded request."""
    return wire.identify(r["service"], r["method"], r["path"], lower(r["headers"]), raw(r["body"]))[:2]


def unplain(v):
    """The reverse of keep.plain()."""
    if isinstance(v, dict):
        return datetime.datetime.fromisoformat(v["$time"]) if "$time" in v else base64.b64decode(v["$bytes"]) if "$bytes" in v else {k: unplain(x) for k, x in v.items()}
    return [unplain(x) for x in v] if isinstance(v, list) else v


def parse(r, status, headers, body):
    m, name = operation(r)
    if name not in m.operation_names:
        return {"?": body.decode(errors="replace")}
    return wire.parse_answer(m, name, wire.protocol(m, r["path"], lower(r["headers"])), status, lower(headers), body)


def tidy(value):
    """Texts that hold JSON are compared as data, not as text."""
    if isinstance(value, dict):
        return {k: tidy(v) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [tidy(v) for v in value]
    if hasattr(value, "itertext"):  # a piece of XML that the SDK does not know
        return "".join(value.itertext())
    if isinstance(value, bytes):
        try:
            value = value.decode()
        except UnicodeDecodeError:
            value = base64.b64encode(value).decode()
    if isinstance(value, str) and value[:1] in "{[" or isinstance(value, str) and value.startswith("%7B"):
        try:
            data = json.loads(unquote(value) if value.startswith("%7B") else value)
            return tidy(data) if isinstance(data, (dict, list)) else value
        except ValueError:
            pass
    return value


class Replay:
    def __init__(self, address):
        self.address, self.ids, self.back = address, {}, {}
        self.op, self.secret, self.sure, self.rows, self.skipped = "", False, True, [], Counter()  # one row for each value: operation, path, real, simulated, how
        self.waiting = defaultdict(list)  # messages of the simulator that real AWS has not delivered yet

    # -- comparing
    def same(self, path, real, sim, service):
        """'equal', 'same form', or the reason why not."""
        field = next((p for p in reversed(path) if not isinstance(p, int)), "")
        if real is None or sim is None:
            return "equal" if real is sim else "missing in the simulator" if sim is None else "only in the simulator"
        if type(real) is type(sim) and real == sim:
            return "equal"
        if field == "ETag" and self.op in ("s3:PutObject", "s3:GetObject", "s3:HeadObject") and not self.secret:
            return "different"  # without a KMS key it is the checksum of the content
        if isinstance(real, str) and self.ids.get(real) == sim:
            return "same form"
        if isinstance(real, bool) or isinstance(sim, bool):
            return "different"
        if isinstance(real, datetime.datetime) or TIME.search(str(field)) and re.fullmatch(r"[\d.TZ:+ -]{10,}", str(real)):
            return "same form" if type(real) is type(sim) and (not isinstance(real, str) or re.sub(r"\.\d+", ".0", re.sub(r"\d", "0", real)) == re.sub(r"\.\d+", ".0", re.sub(r"\d", "0", sim))) else "another form"
        if self.op == "ec2:DescribeImages" and field in ("Name", "Description", "ImageLocation"):  # a newer image has another version in its name
            return "same form" if re.sub(r"\d+", "0", real) == re.sub(r"\d+", "0", str(sim)) else "different"
        if field == "VPCZoneIdentifier":  # a list in one text, in any order
            return "same form" if sorted(self.put(real).split(",")) == sorted(sim.split(",")) else "different"
        if field in OPAQUE and OPAQUE_FOR.get((service, field), True):
            if isinstance(real, str) and isinstance(sim, str) and len(real) > 20:
                self.ids.setdefault(real, sim)  # a later request may send it back
            return "same form" if type(real) is type(sim) and bool(real) == bool(sim) else "another form"
        if not isinstance(real, str) or not isinstance(sim, str):
            return "different"
        sim = sim.replace(self.address, "https://sqs.us-east-1.amazonaws.com") if field == "QueueUrl" else sim  # the simulator has its own address
        if real == sim:
            return "equal"
        if ID.sub(self.form, real) != ID.sub(self.form, sim):
            return "different"
        for a, b in zip(ID.finditer(real), ID.finditer(sim)):
            if a.lastgroup in ("time", "date"):
                continue
            a, b = a.group(), b.group()
            if not self.sure and a not in self.ids and b not in self.back:
                continue
            if self.ids.get(a, b) != b or self.back.get(b, a) != a:
                return "mixed up with another one"
            self.ids[a], self.back[b] = b, a
        return "same form"

    @staticmethod
    def form(m):
        return f"<{m.lastgroup}{re.sub(r'(?<=-)[0-9a-f]+$', '', m.group()) if m.lastgroup == 'aws' else ''}{len(m.group()) if m.lastgroup in ('aws', 'hex') else ''}>"

    def walk(self, op, path, real, sim, service):
        if isinstance(real, dict) and isinstance(sim, dict):
            if not real and not sim:
                self.rows.append((op, path, real, sim, "equal"))
            for k in [*real, *(k for k in sim if k not in real)]:
                self.walk(op, path + (k,), real.get(k), sim.get(k), service)
        elif isinstance(real, list) and isinstance(sim, list):
            if not real and not sim:
                self.rows.append((op, path, real, sim, "equal"))
            for i, (a, b, sure) in enumerate(self.pairs(real, sim)):
                before, self.sure = self.sure, self.sure and sure
                self.walk(op, path + (i,), a, b, service)
                self.sure = before
        elif isinstance(real, (dict, list)) and sim is None or isinstance(sim, (dict, list)) and real is None:
            full, empty = (real, "missing in the simulator") if sim is None else (sim, "only in the simulator")
            for p, v in self.leaves(full, path):
                self.rows.append((op, p, v if sim is None else None, None if sim is None else v, empty))
        else:
            self.rows.append((op, path, real, sim, self.same(path, real, sim, service)))

    def leaves(self, value, path):
        items = value.items() if isinstance(value, dict) else enumerate(value) if isinstance(value, list) else None
        if items is None or not value:
            return [(path, value)]
        return [x for k, v in items for x in self.leaves(v, path + (k,))]

    def pairs(self, real, sim):
        """Lists in AWS answers mostly have no order. Entries belong together if their name, or most of their content, is the same."""
        rest, out = list(sim), []
        translate = lambda v: self.ids.get(v, v) if isinstance(v, str) else v
        real = sorted(real, key=lambda a: not (isinstance(a, dict) and any(isinstance(v, str) and v in self.ids for v in a.values())))  # known ones first
        names = lambda xs, k: [x.get(k) if isinstance(x, dict) and isinstance(x.get(k), (str, int)) else None for x in xs]
        key = next((k for k in KEYS if all(None not in names(xs, k) and len(set(names(xs, k))) == len(xs) for xs in (real, sim))), None)
        if len(real) == len(sim) == 1:
            return [(real[0], sim[0], True)]
        for a in real:
            known = {self.ids[t.group()] for t in ID.finditer(json.dumps(a, default=str)) if t.group() in self.ids}
            alike = lambda x: 5 * sum(i in json.dumps(x, default=str) for i in known) + sum(1 for k in a if isinstance(x, dict) and (translate(a[k]) == x.get(k) or self.put(json.dumps(a[k], default=str, sort_keys=True)) == json.dumps(x.get(k), default=str, sort_keys=True)))
            sure = True
            if key:
                want = self.put(str(a[key]))
                b = next((x for x in rest if str(x[key]) == want), None)
                if b is None:
                    fits = sorted((x for x in rest if ID.sub(self.form, str(x[key])) == ID.sub(self.form, want) and str(x[key]) not in self.back), key=alike, reverse=True)
                    b = fits[0] if fits else None
                    sure = len(fits) < 2 or alike(fits[0]) > alike(fits[1]) or len(a) > 6  # two that look the same: no telling yet which one is which, unless everything is known already
            elif isinstance(a, dict):
                fits = sorted(rest, key=alike, reverse=True)
                b = fits[0] if fits else None
                sure = len(fits) < 2 or alike(fits[0]) > alike(fits[1])
            else:
                b = next((x for x in rest if x == translate(a)), rest[0] if rest else None)
            if b is not None:
                rest.remove(b)
            out.append((a, b, sure))
        return out + [(None, b, True) for b in rest]

    # -- sending
    def put(self, text):
        return re.sub("|".join(map(re.escape, sorted(self.ids, key=len, reverse=True))), lambda m: self.ids[m[0]], text) if self.ids else text

    def send(self, r):
        body = raw(r["body"])
        if "cbor" in lower(r["headers"]).get("content-type", "") and body:
            fill = lambda v: {k: fill(x) for k, x in v.items()} if isinstance(v, dict) else [fill(x) for x in v] if isinstance(v, list) else self.put(v) if isinstance(v, str) else v
            body = cbor2.dumps(fill(cbor2.loads(body)))
        elif "text" in r["body"]:
            body = self.put(body.decode()).encode()
            if b'"PrivateKey": "removed"' in body:
                body = json.dumps({**json.loads(body), **certificate()}).encode()
            if b'"WaitTimeSeconds"' in body:  # the simulator delivers at once
                body = re.sub(rb'"WaitTimeSeconds": ?\d+', b'"WaitTimeSeconds": 0', body)
        headers = {k: self.put(v) for k, v in r["headers"].items()}
        headers["X-Simulator-Seconds"] = str(r["at"])  # as much time passes as in the recording
        headers["Authorization"] = f"AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20261230/{r['region']}/{r['service']}/aws4_request, SignedHeaders=host, Signature=0"
        a = POOL.request(r["method"], self.address + self.put(r["path"]), body=body, headers=headers, redirect=False)
        return a.status, dict(a.headers), a.data

    def one(self, r):
        m, name = operation(r)
        op, status = f"{m.service_name}:{name}", r["status"]
        self.op, self.secret = op, r["answer"].get("ServerSideEncryption") == "aws:kms"
        if name == "ReceiveMessage" and status == 200:
            return self.receive(op, r)
        real = tidy(unplain(r["answer"]))
        code, headers, data = self.send(r)
        sim = tidy(parse(r, code, headers, data))
        if op == "ec2:DescribeImages" and sim.get("Images"):  # the newest image, see keep.py
            sim["Images"] = [max(sim["Images"], key=lambda i: i["CreationDate"])]
        before = len(self.rows)
        self.rows.append((op, ("HTTP status",), status, code, "equal" if status == code else "different"))
        self.walk(op, (), real, sim, r["service"])
        return self.rows[before:]

    def receive(self, op, r):
        """A queue may hand out its messages in any portions, so messages are compared one by one, and what is left at the end is a difference."""
        queue = json.loads(raw(r["body"]))["QueueUrl"]
        real = tidy(unplain(r["answer"])).get("Messages", [])
        code, headers, data = self.send(r)
        self.waiting[queue] += tidy(parse(r, code, headers, data)).get("Messages", [])
        before = len(self.rows)
        self.rows.append((op, ("HTTP status",), 200, code, "equal" if code == 200 else "different"))
        for a in real:
            likeness = lambda b: sum(1 for x in self.trial(a, b) if x[4] in ("equal", "same form"))
            b = max(self.waiting[queue], key=likeness, default=None)
            if b is None:
                self.walk(op, ("Messages", 0), a, None, "sqs")
                continue
            self.waiting[queue].remove(b)
            self.ids[a["ReceiptHandle"]] = b["ReceiptHandle"]
            self.walk(op, ("Messages", 0), a, b, "sqs")
        return self.rows[before:]

    def trial(self, a, b):
        t = Replay(self.address)
        t.ids, t.back = dict(self.ids), dict(self.back)
        t.walk("", (), a, b, "sqs")
        return t.rows

    def flow(self, records):
        for r, why in plan(records):
            if why:
                self.skipped[why] += 1
                if why == "answer of a moment" and r["status"] < 300 and not writes(operation(r)[1]):
                    before = len(self.rows)  # not counted, but the program may have learned names here that it uses later
                    self.one(r)
                    del self.rows[before:]
            else:
                yield r, self.one(r)
        for queue, left in self.waiting.items():
            for m in left:
                self.rows.append(("sqs:ReceiveMessage", ("too many messages",), None, m.get("Body"), "only in the simulator"))


def certificate(name="shop.example.com"):
    """A self-made certificate like the one in the recording: the recording has none, because it would hold a private key."""
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import rsa
    key, who, today = rsa.generate_private_key(65537, 2048), x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME, name)]), datetime.datetime.now(datetime.timezone.utc)
    cert = (x509.CertificateBuilder().subject_name(who).issuer_name(who).public_key(key.public_key()).serial_number(x509.random_serial_number())
            .not_valid_before(today).not_valid_after(today + datetime.timedelta(days=1))
            .add_extension(x509.ExtendedKeyUsage([x509.ExtendedKeyUsageOID.SERVER_AUTH]), False).sign(key, hashes.SHA256()))
    pem = serialization.Encoding.PEM
    return {"Certificate": base64.b64encode(cert.public_bytes(pem)).decode(),
            "PrivateKey": base64.b64encode(key.private_bytes(pem, serialization.PrivateFormat.PKCS8, serialization.NoEncryption())).decode()}


def writes(name):
    return not re.match(r"(Describe|Get|List|Head|Receive|Test|Validate|Simulate|Search|Lookup)", name)


def words(r):
    """Names in a request, to see whether two requests are about the same thing."""
    body = raw(r["body"])
    if "cbor" in lower(r["headers"]).get("content-type", ""):
        body = str(cbor2.loads(body)).encode() if body else b""
    return {w for w in re.findall(r"[\w.-]{6,}", unquote(r["path"].split("?")[0]) + " " + unquote(body.decode(errors="ignore")))
            if re.search(r"\d", w) and not re.fullmatch(r"\d{4}-\d\d-\d\d|[\d.]+", w)}


def canonical(body):
    """The same request may come with its fields in another order."""
    text = body.get("text", "")
    if text[:1] == "{":
        return json.dumps(json.loads(text), sort_keys=True)
    return "&".join(sorted(text.split("&"))) if text.startswith("Action=") else json.dumps(body, sort_keys=True)


def plan(records):
    """Marks answers that were only valid for a moment: the same question was asked again, nobody changed this thing in between,
    and later the answer was another one (creating... ready), or it was an error first (not known yet... fine)."""
    todo = [(r, *operation(r)) for r in records]
    same = lambda r: (r["service"], r["region"], r["method"], r["path"], canonical(r["body"]))
    ids, about, out, again = [same(r) for r in records], [words(r) for r in records], [], set()
    for i, (r, m, name) in enumerate(todo):
        failed = writes(name) and r["status"] >= 400
        if r["status"] >= 500 or re.search(r"Throttl|RequestLimitExceeded|SlowDown|ServiceUnavailable|OperationAborted", r["answer"].get("Error", {}).get("Code", "")):
            out.append((r, "AWS was busy"))
            continue
        if i in again or name == "ReceiveMessage":
            out.append((r, "asked again, same answer" if i in again else None))
            continue
        why, equal = None, []
        for j in range(i + 1, len(todo)):
            later, m2, name2 = todo[j]
            if ids[j] == ids[i]:
                if later["status"] != r["status"] and r["status"] >= 400 or not writes(name) and answer(later) != answer(r):
                    why = "answer of a moment"
                    break
                if writes(name) and not failed:
                    break
                equal.append(j)
            elif not failed and m2 is m and writes(name2) and later["status"] < 300 and about[i] & about[j]:
                break
        if not why:
            again.update(equal)
        out.append((r, why))
    return out


def answer(r):
    return r["status"], json.dumps(r["answer"], sort_keys=True)


GOOD = ("equal", "same form")
