"""Stands between a program and AWS (or the simulator), passes each request on, and writes down request and answer.

    python proxy.py <port> <log.jsonl> [address of a simulator]

Without an address it goes to real AWS and signs again with your own login. The program itself never sees that login:
it must use the random text in PROXY_KEY as its access key, and requests without it are refused.
"""
import base64, hashlib, json, os, re, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import botocore.session, urllib3
from botocore.auth import S3SigV4Auth, SigV4Auth
from botocore.awsrequest import AWSRequest

port, log_path = int(sys.argv[1]), sys.argv[2]
simulator = sys.argv[3] if len(sys.argv) > 3 else None
key = os.environ["PROXY_KEY"]
session = botocore.session.Session(profile=os.environ.get("PROXY_PROFILE")) if not simulator else None
login = session.get_credentials() if session else None
pool, lock, log = urllib3.PoolManager(maxsize=50, retries=False, timeout=120), threading.Lock(), open(log_path, "a")
NAMES = {"monitoring": "cloudwatch", "elasticloadbalancing": "elbv2", "states": "stepfunctions"}  # name in the signature: name in boto3
KEEP = re.compile(r"^(content-type|content-md5|x-amz-|x-amzn-|smithy-protocol|range|if-|cache-control|content-disposition|accept$)", re.I)
DROP = re.compile(r"^(x-amz-date|x-amz-content-sha256|x-amz-security-token|x-amz-decoded-content-length|x-amz-trailer|x-amz-sdk-|x-amz-user-agent)", re.I)
HOP = {"connection", "transfer-encoding", "keep-alive", "server", "date", "content-length", "content-encoding"}
addresses = {}


def address(service, region, headers):
    if simulator:
        return simulator
    with lock:
        if (service, region) not in addresses:
            client = session.create_client(NAMES.get(service, service), region_name=region)
            addresses[service, region] = client.meta.endpoint_url
    return addresses[service, region]


def plain(body):
    """The body without the packing that is used for uploads (aws-chunked)."""
    out, at = b"", 0
    while True:
        end = body.index(b"\r\n", at)
        size = int(body[at:end].split(b";")[0], 16)
        if size == 0:
            return out
        out, at = out + body[end + 2:end + 2 + size], end + 2 + size + 2


def text(data):
    try:
        return {"text": data.decode()}
    except UnicodeDecodeError:
        return {"base64": base64.b64encode(data).decode()}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def answer(self, status, headers, body):
        self.send_response(status)
        for k, v in headers.items():
            if k.lower() not in HOP:
                self.send_header(k, v)
        length = headers.get("content-length", "0") if self.command == "HEAD" else str(len(body))
        self.send_header("Content-Length", length)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def handle_one(self):
        start = time.time()
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            body = b""
            while size := int(self.rfile.readline().split(b";")[0], 16):
                body += self.rfile.read(size)
                self.rfile.readline()
            self.rfile.readline()
        else:
            body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if simulator and self.path.startswith("/moto-api/"):  # settings of the simulator, not a request to AWS
            r = pool.urlopen(self.command, simulator + self.path, body=body)
            return self.answer(r.status, {}, r.data)
        scope = re.search(r"Credential=([^/]+)/\d+/([^/]+)/([^/]+)/aws4_request", self.headers.get("Authorization", ""))
        if not scope or scope[1] != key:
            return self.answer(403, {}, b"this proxy needs its own key")
        region, service = scope[2], scope[3]
        if self.headers.get("X-Amz-Content-Sha256", "").startswith("STREAMING-"):
            body = plain(body)
        headers = {k: v for k, v in self.headers.items() if KEEP.match(k) and not DROP.match(k)}
        encoding = [e for e in self.headers.get("Content-Encoding", "").split(",") if e.strip() and e.strip() != "aws-chunked"]
        if encoding:
            headers["Content-Encoding"] = ",".join(encoding)
        sent = dict(headers)
        base = address(service, region, headers)
        if self.path.startswith("/v20180820/") and not simulator:  # S3 Control has its own address for each account
            base = f"https://{self.headers['x-amz-account-id']}.s3-control.{region}.amazonaws.com"
        url = base.rstrip("/") + self.path
        if simulator:
            sent["Authorization"] = self.headers["Authorization"]
            sent["X-Amz-Date"] = self.headers.get("X-Amz-Date", "")
        else:
            request = AWSRequest(self.command, url, data=body, headers=headers)
            if service == "s3":
                request.headers["X-Amz-Content-SHA256"] = hashlib.sha256(body).hexdigest()
            (S3SigV4Auth if service == "s3" else SigV4Auth)(login.get_frozen_credentials(), service, region).add_auth(request)
            sent = dict(request.headers.items())
        sent["Accept-Encoding"] = "identity"
        r = pool.urlopen(self.command, url, body=body, headers=sent, redirect=False, preload_content=True)
        answer = {k.lower(): v for k, v in r.headers.items()}
        with lock:
            log.write(json.dumps({"start": start, "end": time.time(), "service": service, "region": region, "method": self.command,
                                  "path": self.path, "headers": headers, "body": text(body), "status": r.status,
                                  "answer_headers": answer, "answer": text(r.data)}) + "\n")
            log.flush()
        self.answer(r.status, answer, r.data)

    do_GET = do_PUT = do_POST = do_DELETE = do_HEAD = do_PATCH = handle_one


ThreadingHTTPServer.request_queue_size = 128
ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
