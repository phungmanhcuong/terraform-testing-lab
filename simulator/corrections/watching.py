"""CloudWatch alarms and logs, and CloudTrail"""
import json, re
from datetime import timedelta, timezone

from layer import ACCOUNT, Refuse, after, backend, before, now
from people import exists, listed, role_may, trusts


ALARMS = {}


@after("cloudwatch", "PutMetricAlarm")
def alarm_made(call):
    ALARMS[call.region, call.params["AlarmName"]] = now()


@after("cloudwatch", "DescribeAlarms")
def alarms(call):
    call.answer["LogAlarms"] = []
    for a in call.answer.get("MetricAlarms", []):
        for k in ("Metrics", "StateReasonData"):
            if a.get(k) in ([], {}, "", "{}"):
                a.pop(k)
        a["StateTransitionedTimestamp"] = a["StateUpdatedTimestamp"]
        if a.get("StateReason") == "Unchecked: Initial alarm creation":
            made = ALARMS.get((call.region, a["AlarmName"]), a["AlarmConfigurationUpdatedTimestamp"])
            a["StateValue"] = "INSUFFICIENT_DATA"
            if (now() - made).total_seconds() > 55 and a.get("TreatMissingData") in ("notBreaching", "breaching"):  # the first look at an alarm came after 15 to more than 70 seconds, at random
                looked, period = made + timedelta(seconds=55), a["Period"]
                point = looked.astimezone(timezone.utc).replace(second=0, microsecond=0) - timedelta(seconds=period)
                stamp = lambda t: t.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.") + f"{t.microsecond // 1000:03d}+0000"
                calm, n = a["TreatMissingData"] == "notBreaching", a["EvaluationPeriods"]
                s = "" if n == 1 else "s"
                a.update(StateValue="OK" if calm else "ALARM", StateUpdatedTimestamp=looked, StateTransitionedTimestamp=looked,
                         StateReason=f"Threshold Crossed: no datapoints were received for {n} period{s} and {n} missing datapoint{s} {'was' if n == 1 else 'were'} treated as [{'NonBreaching' if calm else 'Breaching'}].",
                         StateReasonData=json.dumps({"version": "1.0", "queryDate": stamp(looked), "statistic": a.get("Statistic"), "period": period, "recentDatapoints": [],
                                                     "threshold": a["Threshold"], "evaluatedDatapoints": [{"timestamp": stamp(point)}]}))


@after("logs", "DescribeLogGroups")
def groups(call):
    for g in call.answer["logGroups"]:
        g.setdefault("logGroupClass", "STANDARD")
        g.setdefault("deletionProtectionEnabled", False)
        g.setdefault("bearerTokenAuthenticationEnabled", False)


FILTERS = {}


@after("logs", "PutMetricFilter")
def filter_made(call):
    import time
    FILTERS[call.region, call.params["logGroupName"], call.params["filterName"]] = int(time.time() * 1000)


@after("logs", "DescribeMetricFilters")
def filters(call):
    for f in call.answer["metricFilters"]:
        f["creationTime"] = FILTERS.get((call.region, f["logGroupName"], f["filterName"]), f.get("creationTime", 0))
        f["applyOnTransformedLogs"] = bool(f.get("applyOnTransformedLogs"))
        for t in f["metricTransformations"]:
            if t.get("defaultValue") not in (None, ""):
                t["defaultValue"] = float(t["defaultValue"])
            else:
                t.pop("defaultValue", None)


def bucket_lets_trail_write(name, trail):
    import json
    from people import decide
    b = backend("s3").buckets.get(name)
    if b is None:
        return None
    if not b.policy:
        return False
    policy, ask = json.loads(b.policy), ["cloudtrail.amazonaws.com"]
    look = decide(policy, ask, "s3:GetBucketAcl", f"arn:aws:s3:::{name}", {"aws:sourcearn": trail, "aws:sourceaccount": ACCOUNT})
    write = decide(policy, ask, "s3:PutObject", f"arn:aws:s3:::{name}/AWSLogs/{ACCOUNT}/CloudTrail/x",
                   {"aws:sourcearn": trail, "aws:sourceaccount": ACCOUNT, "s3:x-amz-acl": "bucket-owner-full-control"})
    return look == write == "Allow"


@before("cloudtrail", "CreateTrail", "UpdateTrail")
def everything_is_there(call):
    p = call.params
    role, group = p.get("CloudWatchLogsRoleArn"), p.get("CloudWatchLogsLogGroupArn")
    if role and not trusts(role, "cloudtrail.amazonaws.com"):
        raise Refuse("InvalidCloudWatchLogsRoleArnException", "Access denied. Verify in IAM that the role has adequate trust relationships.")
    if group and not any(g.arn.rstrip(":*") == group.rstrip(":*") for g in backend("logs", call.region).groups.values()):
        raise Refuse("InvalidCloudWatchLogsLogGroupArnException", "Access denied. Check the permissions for your role.")
    if role and not role_may(role, "logs:PutLogEvents", group.rstrip("*").rstrip(":") + f":log-stream:{ACCOUNT}_CloudTrail_{call.region}"):
        raise Refuse("InvalidCloudWatchLogsLogGroupArnException", "Access denied. Check the permissions for your role.")
    name = p.get("Name", "").split("/")[-1]
    if p.get("S3BucketName"):
        fine = bucket_lets_trail_write(p["S3BucketName"], f"arn:aws:cloudtrail:{call.region}:{ACCOUNT}:trail/{name}")
        if fine is False:
            raise Refuse("InsufficientS3BucketPolicyException", f"Incorrect S3 bucket policy is detected for bucket: {p['S3BucketName']}")
    if p.get("KmsKeyId"):
        from corrections.kms import find
        if find(backend("kms", call.region), p["KmsKeyId"]) is None:
            raise Refuse("KmsKeyNotFoundException", f"KMS key {p['KmsKeyId']} is not found.")


@after("cloudtrail", "CreateTrail", "UpdateTrail")
def recursive(call):
    """AWS makes two folders in the bucket at once. So the bucket is not empty any more, and cannot simply be deleted."""
    call.answer["RecursiveLogging"] = True
    name = call.params.get("S3BucketName")
    if name and name in backend("s3").buckets:
        for folder in ("CloudTrail", *(["CloudTrail-Digest"] if call.params.get("EnableLogFileValidation") else [])):
            backend("s3").put_object(name, f"AWSLogs/{ACCOUNT}/{folder}/", b"")


@after("cloudtrail", "DescribeTrails")
def recursive_all(call):
    for t in call.answer["trailList"]:
        t["RecursiveLogging"] = True


@after("cloudtrail", "GetEventSelectors", "PutEventSelectors")
def selectors(call):
    if not call.answer.get("AdvancedEventSelectors"):
        call.answer.pop("AdvancedEventSelectors", None)
    for s in call.answer.get("EventSelectors", []):
        s.setdefault("ExcludeManagementEventSources", [])


@before("cloudtrail", "PutEventSelectors")
def slash_at_the_end(call):
    """The files of a bucket are written as bucket/ - the name of the bucket alone is refused."""
    for s in call.params.get("EventSelectors") or []:
        for d in s.get("DataResources") or []:
            if d["Type"] == "AWS::S3::Object" and any(re.fullmatch(r"arn:aws:s3:::[^/]+", v) for v in d.get("Values") or []):
                raise Refuse("InvalidEventSelectorsException", "One or more DataResources.Values values are invalid.")


@after("cloudtrail", "GetTrailStatus")
def not_delivered_yet(call):
    """The first files come after about five minutes. When lines reach CloudWatch depends on what else happens in the account."""
    call.answer.pop("LatestDeliveryTime", None)
    for k in ("LatestDeliveryAttemptTime", "LatestNotificationAttemptTime", "LatestNotificationAttemptSucceeded", "LatestDeliveryAttemptSucceeded", "TimeLoggingStopped"):
        call.answer[k] = "" if k != "TimeLoggingStopped" or call.answer.get("IsLogging") else call.answer.get(k, "")
