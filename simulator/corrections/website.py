"""CloudFront: certificates and firewalls must exist, IDs start with E, and nothing is listed that was not asked for."""
import random, string
from datetime import datetime, timezone

import moto.cloudfront.models as cloudfront

from layer import ACCOUNT, Refuse, after, backend, before


def random_id(uppercase=True, length=14):
    if uppercase:
        return "E" + "".join(random.choices(string.ascii_uppercase + string.digits, k=length - 1))
    return "d" + "".join(random.choices(string.ascii_lowercase + string.digits, k=13))


cloudfront.random_id = random_id
CHANGED = {}


def config(call):
    from moto.core.parse import PROTOCOL_PARSERS
    import xmltodict
    d = xmltodict.parse(call.body)
    d = d.get("DistributionConfigWithTags", d)
    return d.get("DistributionConfig", d)


@before("cloudfront", "CreateDistribution", "CreateDistributionWithTags", "UpdateDistribution")
def things_exist(call):
    c = config(call)
    wall = c.get("WebACLId") or ""
    if wall.startswith("arn:") and not any(a.arn == wall for r in ("us-east-1",) for a in backend("wafv2", r).wacls.values()):
        raise Refuse("InvalidWebACLId", "Web ACL is not accessible by the requester.", 400)
    arn = (c.get("ViewerCertificate") or {}).get("ACMCertificateArn")
    if arn and backend("acm", "us-east-1")._certificates.get(arn) is None:
        raise Refuse("InvalidViewerCertificate", "The specified SSL certificate doesn't exist, isn't in us-east-1 region, isn't valid, or doesn't include a valid certificate chain.", 400)


def no_empty(v):
    """AWS leaves out empty lists. Moto sends them."""
    if isinstance(v, dict):
        return {k: no_empty(x) for k, x in v.items() if not (k in ("Items", "AliasICPRecordals") and x in ([], None))}
    return [no_empty(x) for x in v] if isinstance(v, list) else v


@after("cloudfront", "CreateDistribution", "CreateDistributionWithTags", "GetDistribution", "UpdateDistribution", "GetDistributionConfig")
def distribution(call):
    d = call.answer.get("Distribution") or {"DistributionConfig": call.answer["DistributionConfig"], "Id": call.uri["Id"]}
    if call.operation != "GetDistributionConfig":
        if call.operation != "GetDistribution":
            CHANGED[d["Id"]] = datetime.now(timezone.utc)
        d["LastModifiedTime"] = CHANGED.get(d["Id"], d["LastModifiedTime"])
        if call.operation == "UpdateDistribution":
            d["Status"] = "InProgress"
    c = d["DistributionConfig"]
    behaviors = [c["DefaultCacheBehavior"], *c.get("CacheBehaviors", {}).get("Items", [])]
    for b in behaviors:
        if b.get("CachePolicyId"):  # the old way of settings is not shown next to the new one
            for k in ("ForwardedValues", "MinTTL", "DefaultTTL", "MaxTTL"):
                b.pop(k, None)
        for k in ("RealtimeLogConfigArn", "OriginRequestPolicyId", "ResponseHeadersPolicyId", "CachePolicyId"):
            if not b.get(k):
                b.pop(k, None)
        b.setdefault("GrpcConfig", {"Enabled": False})
    for o in c["Origins"]["Items"]:
        if "S3OriginConfig" in o and "CustomOriginConfig" not in o:
            o["S3OriginConfig"].setdefault("OriginReadTimeout", 30)
        elif not (o.get("S3OriginConfig") or {}).get("OriginAccessIdentity"):
            o.pop("S3OriginConfig", None)
    v = c["ViewerCertificate"]
    if v.get("ACMCertificateArn"):
        v.update(CloudFrontDefaultCertificate=False, Certificate=v["ACMCertificateArn"], CertificateSource="acm")
    else:
        v.update(CloudFrontDefaultCertificate=True, SSLSupportMethod="vip", MinimumProtocolVersion="TLSv1", CertificateSource="cloudfront")
    for k in ("IAMCertificateId", "ACMCertificateArn", "Certificate"):
        if not v.get(k):
            v.pop(k, None)
    call.answer.update(no_empty(call.answer))


@after("cloudfront", "CreateOriginAccessControl")
def address(call):
    call.answer["Location"] = "https://cloudfront.amazonaws.com/2020-05-31/origin-access-control/" + call.answer["OriginAccessControl"]["Id"]
