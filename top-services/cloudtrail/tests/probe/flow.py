"""The simulator stores trail, filters and alarms, but does not compare events with filters.
The function matches() does that for the simple filters used here. run-aws-cli.sh top asks real AWS the same."""
import boto3, json, os, re, sys
q = json.load(sys.stdin)
trail_api, logs, watch = (boto3.client(c) for c in ("cloudtrail", "logs", "cloudwatch"))


def value(event, path):
    for part in path.split("."):
        event = event.get(part) if isinstance(event, dict) else None
    return event


def matches(pattern, event):
    text = re.sub(r'\$\.([\w.]+)\s*(!?=)\s*"([^"]*)"', lambda m: str((value(event, m[1]) == m[3]) == (m[2] == "=")), pattern.strip()[1:-1])
    assert re.fullmatch(r"(True|False|&&|\|\||[()\s])+", text), "this filter is not understood: " + pattern
    return eval(text.replace("&&", " and ").replace("||", " or ").strip())


def alerts(event):
    """Names of the alarms that really tell someone about this event."""
    hit = []
    for f in logs.describe_metric_filters(logGroupName=q["log_group"])["metricFilters"]:
        if matches(f["filterPattern"], event):
            m = f["metricTransformations"][0]
            for a in watch.describe_alarms()["MetricAlarms"]:
                if (a["Namespace"], a["MetricName"]) == (m["metricNamespace"], m["metricName"]) and q["topic"] in a["AlarmActions"]:
                    hit.append(m["metricName"])
    return ", ".join(sorted(hit)) or "nothing"


t = trail_api.get_trail(Name=q["trail"])["Trail"]
sel = trail_api.get_event_selectors(TrailName=q["trail"])["EventSelectors"][0]
files = [v.removeprefix("arn:aws:s3:::").rstrip("/") for d in sel.get("DataResources", []) for v in d["Values"]]
found = {
    "trail": ", ".join(["on" if trail_api.get_trail_status(Name=q["trail"])["IsLogging"] else "off",
                        "all regions" if t["IsMultiRegionTrail"] else "one region",
                        "files are checked" if t["LogFileValidationEnabled"] else "files are not checked"]),
    "logged": {"All": "reading and writing", "WriteOnly": "writing", "ReadOnly": "reading"}[sel["ReadWriteType"]] + ", files of " + (", ".join(files) or "nothing"),
}
events = json.load(open(os.path.join(os.path.dirname(__file__), "events.json")))
found.update({name: alerts(e) for name, e in events.items()})
print(json.dumps(found))
