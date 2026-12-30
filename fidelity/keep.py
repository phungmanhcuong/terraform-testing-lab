"""Makes the recordings that go into Git: the requests, and the answers of real AWS as the SDK reads them. Nothing private.

    python keep.py <name of the set> <folder of a real run> ...

Replaced: account number, names of the login, IDs of owners, signed links and the random name of the run.
Left out: everything in lists of the whole account that does not belong to this run.
"""
import base64, datetime, gzip, json, re, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "simulator")]
import cbor2
import wire
from replay import lower, operation, raw, tidy

ME = {"User": {"Path": "/", "UserName": "terraform", "UserId": "AIDAJ2UCCR6DPCEXAMPLE", "Arn": "arn:aws:iam::111122223333:user/terraform"}}


def scrub(text, account, name, login):
    text = text.replace(account, "111122223333").replace(name.split("-")[1], "00000000")
    text = re.sub(r"((?:pre_shared_key|PreSharedKey)(?:>|&gt;|\\*\": ?\\*\"))[\w.]{8,64}", r"\g<1>removed.secret.of.a.deleted.line", text)
    text = re.sub(r'("value\\*": ?\\*")[A-Za-z0-9]{40}(?=\\*")', r"\g<1>" + "removed0" * 5, text)
    text = re.sub(r"https://[^\"\\<> ]+X-Amz-[^\"\\<> ]+", "https://signed-link.example.com/", text)
    text = re.sub(rf"\b{re.escape(login)}\b", "terraform", text)
    text = re.sub(r'("ID": ")[0-9a-f]{64}', r"\g<1>" + "75aa57f09aa0c8caeab4f8c24e99d10f8e7faeebf76c078efc7c6caea54ba06a", text)
    text = re.sub(r'(sourceIPAddress\\*": ?\\*")[^"\\]+', r"\g<1>203.0.113.7", text)
    text = re.sub(r'(ownerIdentity\\*": ?\{\\*"principalId\\*": ?\\*")[^"\\]+', r"\g<1>A3NL1KOZZKExample", text)
    return re.sub(r"\b(AIDA|AKIA|ASIA)[A-Z0-9]{12,17}\b", "AIDAJ2UCCR6DPCEXAMPLE", text)


def plain(v):
    """Times and bytes in a form that JSON can hold, see replay.unplain()."""
    if isinstance(v, dict):
        return {k: plain(x) for k, x in v.items()}
    if isinstance(v, (list, tuple)):
        return [plain(x) for x in v]
    if isinstance(v, datetime.datetime):
        return {"$time": v.astimezone(datetime.timezone.utc).isoformat()}
    if hasattr(v, "itertext"):  # a piece of XML that the SDK does not know
        return "".join(v.itertext())
    if isinstance(v, bytes):
        try:
            return v.decode()
        except UnicodeDecodeError:
            return {"$bytes": base64.b64encode(v).decode()}
    return v


def ours(answer, name, body):
    """Lists of the whole account also show what other runs, and the owner of the account, have there."""
    if name in body:  # asked for this run only
        return answer
    return {k: [x for x in v if name in json.dumps(x, default=str)] if isinstance(v, list) else v for k, v in answer.items()}


WHOLE_ACCOUNT = {"dynamodb:ListTables", "cloudwatch:DescribeAlarms", "ecs:ListClusters", "elbv2:DescribeLoadBalancers", "elbv2:DescribeTargetGroups", "s3:ListBuckets",
                 "sns:ListTopics", "sqs:ListQueues", "kms:ListAliases", "kms:ListKeys", "logs:DescribeLogGroups", "events:ListRules", "cloudfront:ListDistributions",
                 "cloudfront:ListOriginAccessControls", "acm:ListCertificates", "lambda:ListFunctions", "stepfunctions:ListStateMachines", "autoscaling:DescribeAutoScalingGroups"}

if __name__ == "__main__":
    import boto3
    login = boto3.client("sts").get_caller_identity()["Arn"].split("/")[-1]  # looked up, so that it is written nowhere
    out = HERE / "recordings" / sys.argv[1]
    out.mkdir(parents=True, exist_ok=True)
    for folder in map(Path, sys.argv[2:]):
        v = json.loads((folder / "verdict.json").read_text())
        rows = sorted(map(json.loads, open(folder / "requests.jsonl")), key=lambda r: r["end"])
        kept, begin, left_out, strange, known = [], rows[0]["start"], 0, 0, set()
        others = re.compile(r"tftest-(?!" + re.escape(v["name"].removeprefix("tftest-")) + r"\b)[0-9a-f]{8}-[a-z0-9]+")
        for r in rows:
            m, name = operation(r)
            data = raw(r["body"])
            text = r["path"] + (str(cbor2.loads(data)) if data and "cbor" in lower(r["headers"]).get("content-type", "") else data.decode(errors="ignore"))
            ids = set(re.findall(r"\b(?:[a-z]{1,10}-){1,3}[0-9a-f]{17}\b", text))
            if others.search(text) or ids - known and name.startswith("Describe"):  # about a thing of a run at the same time
                strange += 1
                continue
            known |= ids | set(re.findall(r"\b(?:[a-z]{1,10}-){1,3}[0-9a-f]{17}\b", raw(r["answer"]).decode(errors="ignore")))
            key, status = f"{m.service_name}:{name}", r["status"]
            answer = wire.parse_answer(m, name, wire.protocol(m, r["path"], lower(r["headers"])), status, lower(r["answer_headers"]), raw(r["answer"])) if name in m.operation_names else {}
            if key == "iam:GetUser" and "User" not in answer:  # the recorder signs it for the region of the test, and AWS knows IAM in one only
                strange += 1
                continue
            if key == "iam:GetUser":
                answer = {"User": {**ME["User"], "CreateDate": answer["User"]["CreateDate"]}}
            if key == "ec2:DescribeImages" and answer.get("Images"):  # a catalogue that changes every week: only the newest one, which the lab uses
                answer = {"Images": [max(answer["Images"], key=lambda i: i["CreationDate"])]}
            if key in WHOLE_ACCOUNT:
                if key == "kms:ListAliases":  # keeps the names of our key; the rest belongs to the account
                    before, answer = answer, {**answer, "Aliases": [a for a in answer.get("Aliases", []) if v["name"] in a["AliasName"]]}
                    left_out += len(before.get("Aliases", [])) - len(answer["Aliases"])
                else:
                    before, answer = answer, ours(answer, v["name"], raw(r["body"]).decode(errors="ignore"))
                    left_out += len(json.dumps(plain(before))) > len(json.dumps(plain(answer)))
            body = r["body"]
            if key == "acm:ImportCertificate":  # the replay makes its own certificate
                body = {"text": json.dumps({**json.loads(body["text"]), "PrivateKey": "removed", "Certificate": "removed"})}
            if "base64" in body:  # CBOR or zip: the same length keeps the packing valid
                data = base64.b64decode(body["base64"]).replace(v["account"].encode(), b"111122223333").replace(v["name"].split("-")[1].encode(), b"00000000")
                body = {"base64": base64.b64encode(data).decode()}
            kept.append(scrub(json.dumps({"at": round(r["end"] - begin, 1), "service": r["service"], "region": r["region"], "method": r["method"], "path": r["path"],
                                          "headers": r["headers"], "body": body, "status": status, "answer": plain(answer)}), v["account"], v["name"], login))
        head = {k: v[k] for k in ("flow", "fault", "verdict", "seconds")}
        with gzip.GzipFile(out / f"{folder.name}.jsonl.gz", "wb", mtime=0) as f:
            f.write(("\n".join([json.dumps(head), *kept]) + "\n").encode())
        print(folder.name, len(kept), "requests,", v["verdict"], f"({left_out} lists shortened, {strange} requests about other runs left out)" if left_out or strange else "")
