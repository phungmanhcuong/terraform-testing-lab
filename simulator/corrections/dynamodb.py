"""DynamoDB: a table is first CREATING and later DELETING, has an ID, and counts its items only every few hours.
A copy in another region is a table there, with the same items."""
import copy, uuid
from datetime import datetime, timezone

from layer import ACCOUNT, Ready, Refuse, after, backend, before, now

IDS = {}


def tidy(call, t):
    arn = t["TableArn"]
    table = call.state().tables.get(t["TableName"]) if call.operation != "DeleteTable" else None
    t["TableId"] = IDS.setdefault(arn, str(uuid.uuid4()))
    for k in ("LocalSecondaryIndexes", "GlobalSecondaryIndexes"):
        if not t.get(k):
            t.pop(k, None)
    t["ItemCount"] = t["TableSizeBytes"] = 0  # updated about every six hours
    if t.get("BillingModeSummary", {}).get("BillingMode") == "PROVISIONED" and "UpdateTable" != call.operation:
        t.pop("BillingModeSummary")
    copies = [r for r in COPIES.get(t["TableName"], []) if r != call.region] if call.region in COPIES.get(t["TableName"], []) else []
    if copies and call.operation != "DeleteTable":
        warm = {"WarmThroughput": t["WarmThroughput"]} if call.operation == "DescribeTable" and t.get("WarmThroughput") else {}
        t.update(GlobalTableVersion="2019.11.21", GlobalTableSettingsReplicationMode="ENABLED_WITH_OVERRIDES",
                 Replicas=[{"RegionName": r, "ReplicaStatus": "ACTIVE", "GlobalTableSettingsReplicationMode": "ENABLED_WITH_OVERRIDES", **warm} for r in copies])
        if call.operation == "DescribeTable":
            t["DisassociationProtectionEnabled"] = True
    return table


COPIES = {}


@before("dynamodb", "UpdateTable")
def copies(call):
    name = call.params["TableName"].split("/")[-1]
    here = call.state().tables.get(name)
    if here is None:
        return
    for u in call.params.get("ReplicaUpdates") or []:
        if "Create" in u:
            region = u["Create"]["RegionName"]
            there = copy.copy(here)  # the items are the same ones, so each side sees what the other one writes
            there.region_name, there.created_at = region, datetime.now(timezone.utc).replace(tzinfo=None)
            there.table_arn = f"arn:aws:dynamodb:{region}:{ACCOUNT}:table/{name}"
            there.continuous_backups = copy.deepcopy(OFF)
            backend("dynamodb", region).tables[name] = there
            COPIES[name] = sorted({*COPIES.get(name, []), call.region, region})
        if "Delete" in u:
            region = u["Delete"]["RegionName"]
            backend("dynamodb", region).tables.pop(name, None)
            COPIES[name] = [r for r in COPIES.get(name, []) if r != region]
            call.removed = region


OFF = {"ContinuousBackupsStatus": "ENABLED", "PointInTimeRecoveryDescription": {"PointInTimeRecoveryStatus": "DISABLED"}}


@after("dynamodb", "UpdateTable")
def updating(call):
    t = call.answer["TableDescription"]
    tidy(call, t)
    if t.get("BillingModeSummary"):
        t["BillingModeSummary"].setdefault("LastUpdateToPayPerRequestDateTime", t["CreationDateTime"])
    t["TableStatus"] = "UPDATING"
    changes = call.params.get("ReplicaUpdates") or []
    if changes:
        t.update(GlobalTableVersion="2019.11.21", GlobalTableSettingsReplicationMode="ENABLED_WITH_OVERRIDES")
        gone = [u["Delete"]["RegionName"] for u in changes if "Delete" in u]
        t.pop("Replicas", None)
        if gone:  # still shown while it goes away
            t["Replicas"] = [{"RegionName": r, "ReplicaStatus": "ACTIVE", "GlobalTableSettingsReplicationMode": "ENABLED_WITH_OVERRIDES"} for r in gone]


@after("dynamodb", "CreateTable")
def creating(call):
    t = call.answer["TableDescription"]
    tidy(call, t)
    t["TableStatus"] = "CREATING"
    t.pop("WarmThroughput", None)
    for i in t.get("GlobalSecondaryIndexes", []):
        i["IndexStatus"] = "CREATING"
        i.pop("WarmThroughput", None)
        i.update(IndexSizeBytes=0, ItemCount=0)


@after("dynamodb", "DeleteTable")
def deleting(call):
    t = call.answer["TableDescription"]
    tidy(call, t)
    if t.get("BillingModeSummary"):
        t["BillingModeSummary"]["LastUpdateToPayPerRequestDateTime"] = t["CreationDateTime"]
    t["TableStatus"] = "DELETING"
    for k in ("AttributeDefinitions", "KeySchema", "CreationDateTime", "WarmThroughput"):
        t.pop(k, None)
    IDS.pop(t["TableArn"], None)


@after("dynamodb", "DescribeTable")
def describe(call):
    t = call.answer["Table"]
    tidy(call, t)
    if t.get("BillingModeSummary"):
        t["BillingModeSummary"].setdefault("LastUpdateToPayPerRequestDateTime", t["CreationDateTime"])


GOING, GONE_AFTER = {}, 4  # seconds. On real AWS it was between 4 and 7.7


@after("dynamodb", "DeleteTable")
def goes_away(call):
    t = call.answer["TableDescription"]
    GOING[call.region, t["TableName"]] = now(), dict(t)


def going(call, name):
    since, last = GOING.get((call.region, name.split("/")[-1]), (None, None))
    if since is not None and (now() - since).total_seconds() < GONE_AFTER and name.split("/")[-1] not in call.state().tables:
        return last


@before("dynamodb", "CreateTable")
def name_is_taken(call):
    """The name of a deleted table is free only after some seconds."""
    name = call.params["TableName"]
    if going(call, name):
        raise Refuse("ResourceInUseException", f"Table already exists: {name}")


@before("dynamodb", "DescribeTable")
def still_there(call):
    last = going(call, call.params["TableName"])
    if last:
        raise Ready({"Table": last})
