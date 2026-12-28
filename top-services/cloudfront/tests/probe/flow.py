"""The simulator stores the distribution, but serves no requests.
So this probe reads the stored settings and answers a request in the way CloudFront documents it."""
import boto3, fnmatch, json, sys
q = json.load(sys.stdin)
s3, cf = boto3.client("s3"), boto3.client("cloudfront")
d = cf.get_distribution(Id=q["id"])["Distribution"]
c, arn = d["DistributionConfig"], d["ARN"]
STORED = {"658327ea-f89d-4fab-a63d-7e88639e58f6": "stored", "4135ea2d-6df8-44a3-9df3-4b5a84be39ad": "new each time"}
OWN_HOST = "b689b0a8-53d0-40ab-baf2-68738e2966ac"


def bucket_allows(distribution):
    for s in json.loads(s3.get_bucket_policy(Bucket=q["bucket"])["Policy"])["Statement"]:
        only = s.get("Condition", {}).get("StringEquals", {}).get("AWS:SourceArn")
        if s["Principal"] == {"Service": "cloudfront.amazonaws.com"} and only in (None, distribution):
            return True
    return False


def visit(path, method="GET", protocol="https", again=True):
    rules = c.get("CacheBehaviors", {}).get("Items", [])
    b = next((r for r in rules if fnmatch.fnmatchcase(path, "/" + r["PathPattern"].lstrip("/"))), c["DefaultCacheBehavior"])
    if protocol == "http" and b["ViewerProtocolPolicy"] != "allow-all":
        return "redirect to https" if b["ViewerProtocolPolicy"] == "redirect-to-https" else "403"
    if method not in b["AllowedMethods"]["Items"]:
        return "403 method not allowed"
    origin = next(o for o in c["Origins"]["Items"] if o["Id"] == b["TargetOriginId"])
    stored = STORED.get(b.get("CachePolicyId"), "unknown")
    if "CustomOriginConfig" in origin:
        host = origin["DomainName"] if b.get("OriginRequestPolicyId") == OWN_HOST else q["domain"]
        way = {"https-only": "https", "http-only": "http"}.get(origin["CustomOriginConfig"]["OriginProtocolPolicy"], protocol)
        return f"{origin['Id']} {path}, {stored}, host {host}, {way}"
    key = path.lstrip("/") or c.get("DefaultRootObject", "")
    files = [o["Key"] for o in s3.list_objects_v2(Bucket=q["bucket"]).get("Contents", [])]
    if key in files and origin.get("OriginAccessControlId") and bucket_allows(arn):
        return f"{origin['Id']} {key}, {stored}"
    page = next((e for e in c.get("CustomErrorResponses", {}).get("Items", []) if e["ErrorCode"] == 403 and e.get("ResponsePagePath")), None)
    return visit(page["ResponsePagePath"], again=False) if page and again else "403"


s3.put_object(Bucket=q["bucket"], Key="index.html", Body=b"<h1>Shop</h1>")
print(json.dumps({
    "start": visit("/", again=False),
    "without_encryption": visit("/", protocol="http"),
    "page_of_the_app": visit("/orders/7"),
    "api": visit("/api/orders"),
    "api_order": visit("/api/orders", method="POST"),
    "own_address": "yes" if q["domain"] in c["Aliases"].get("Items", []) else "no",
    "bucket_for_others": "open" if bucket_allows(arn + "X") else "closed",
}))
