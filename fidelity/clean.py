"""Lists or deletes what one recording left in AWS. Only names or tags that start with tftest-<run> are touched.

    python clean.py list|delete <run, 8 characters>
"""
import json, re, sys, time
from concurrent.futures import ThreadPoolExecutor

import boto3
from botocore.config import Config
from botocore.exceptions import ClientError

mode, run = sys.argv[1], sys.argv[2]
assert mode in ("list", "delete") and re.fullmatch(r"[0-9a-f]{8}", run), __doc__
P = f"tftest-{run}"
HOME, COPY = "us-east-1", "us-west-2"
conf = Config(retries={"max_attempts": 8, "mode": "adaptive"})


def c(service, region=HOME):
    return boto3.client(service, region_name=region, config=conf)


def pages(client, method, key, **kw):
    if client.can_paginate(method):
        return [x for p in client.get_paginator(method).paginate(**kw) for x in p.get(key, [])]
    return getattr(client, method)(**kw).get(key, [])


def ours(name):
    return str(name).split("/")[-1].startswith(P) or f"/{P}" in str(name)


def tagged(kind, id_):
    ec2 = c("ec2")
    return [t["ResourceId"] for t in pages(ec2, "describe_tags", "Tags", Filters=[{"Name": "resource-type", "Values": [kind]}, {"Name": "tag:run", "Values": [P + "*"]}])]


def quiet(f, *a, **k):
    try:
        return f(*a, **k)
    except ClientError as e:
        if not re.search(r"NotFound|NoSuch|NonExistent|does not exist|not found|Could not find", str(e)):
            print("   ", str(e)[:200].replace("\n", " "))


def bucket_gone(name, region):
    s3 = c("s3", region)
    for p in s3.get_paginator("list_object_versions").paginate(Bucket=name):
        for v in p.get("Versions", []) + p.get("DeleteMarkers", []):
            s3.delete_object(Bucket=name, Key=v["Key"], VersionId=v["VersionId"])
    s3.delete_bucket(Bucket=name)


def role_gone(name):
    iam = c("iam")
    for a in iam.list_attached_role_policies(RoleName=name)["AttachedPolicies"]:
        iam.detach_role_policy(RoleName=name, PolicyArn=a["PolicyArn"])
    for a in iam.list_role_policies(RoleName=name)["PolicyNames"]:
        iam.delete_role_policy(RoleName=name, PolicyName=a)
    iam.delete_role(RoleName=name)


def profile_gone(name):
    iam = c("iam")
    for r in iam.get_instance_profile(InstanceProfileName=name)["InstanceProfile"]["Roles"]:
        iam.remove_role_from_instance_profile(InstanceProfileName=name, RoleName=r["RoleName"])
    iam.delete_instance_profile(InstanceProfileName=name)


def key_gone(key, region=HOME):
    kms, me = c("kms", region), c("sts").get_caller_identity()["Account"]
    policy = {"Version": "2012-10-17", "Statement": [{"Effect": "Allow", "Principal": {"AWS": f"arn:aws:iam::{me}:root"}, "Action": "kms:*", "Resource": "*"}]}
    quiet(kms.put_key_policy, KeyId=key, PolicyName="default", Policy=json.dumps(policy))  # a tested policy may lock us out
    kms.schedule_key_deletion(KeyId=key, PendingWindowInDays=7)


def keys():
    kms = c("kms")
    found = [t["ResourceARN"] for t in pages(c("resourcegroupstaggingapi"), "get_resources", "ResourceTagMappingList", ResourceTypeFilters=["kms:key"]) if any(x["Key"] == "run" and x["Value"].startswith(P) for x in t["Tags"])]
    return [k for k in found if (kms.describe_key(KeyId=k)["KeyMetadata"]["KeyState"] != "PendingDeletion")]


def bus_gone(name):
    e = c("events")
    for r in pages(e, "list_rules", "Rules", EventBusName=name):
        ids = [t["Id"] for t in e.list_targets_by_rule(Rule=r["Name"], EventBusName=name)["Targets"]]
        ids and e.remove_targets(Rule=r["Name"], EventBusName=name, Ids=ids)
        e.delete_rule(Name=r["Name"], EventBusName=name)
    e.delete_event_bus(Name=name)


def rule_gone(name):
    e = c("events")
    ids = [t["Id"] for t in e.list_targets_by_rule(Rule=name)["Targets"]]
    ids and e.remove_targets(Rule=name, Ids=ids)
    e.delete_rule(Name=name)


def cluster_gone(arn):
    ecs = c("ecs")
    for s in pages(ecs, "list_services", "serviceArns", cluster=arn):
        ecs.delete_service(cluster=arn, service=s, force=True)
    for t in pages(ecs, "list_tasks", "taskArns", cluster=arn):
        quiet(ecs.stop_task, cluster=arn, task=t)
    time.sleep(5)
    ecs.delete_cluster(cluster=arn)


def distribution_gone(id_):
    cf = c("cloudfront")
    d = cf.get_distribution_config(Id=id_)
    if d["DistributionConfig"]["Enabled"]:
        d["DistributionConfig"]["Enabled"] = False
        d = cf.update_distribution(Id=id_, IfMatch=d["ETag"], DistributionConfig=d["DistributionConfig"])
        cf.get_waiter("distribution_deployed").wait(Id=id_)
    cf.delete_distribution(Id=id_, IfMatch=cf.get_distribution_config(Id=id_)["ETag"])


def oac_gone(id_):
    cf = c("cloudfront")
    cf.delete_origin_access_control(Id=id_, IfMatch=cf.get_origin_access_control(Id=id_)["ETag"])


def network_gone(vpc):
    ec2, f = c("ec2"), lambda n: [{"Name": n, "Values": [vpc]}]
    for g in ec2.describe_internet_gateways(Filters=f("attachment.vpc-id"))["InternetGateways"]:
        ec2.detach_internet_gateway(InternetGatewayId=g["InternetGatewayId"], VpcId=vpc)
        ec2.delete_internet_gateway(InternetGatewayId=g["InternetGatewayId"])
    for s in ec2.describe_subnets(Filters=f("vpc-id"))["Subnets"]:
        quiet(ec2.delete_subnet, SubnetId=s["SubnetId"])
    groups = [g for g in ec2.describe_security_groups(Filters=f("vpc-id"))["SecurityGroups"] if g["GroupName"] != "default"]
    for g in groups:
        g["IpPermissions"] and ec2.revoke_security_group_ingress(GroupId=g["GroupId"], IpPermissions=g["IpPermissions"])
        g["IpPermissionsEgress"] and ec2.revoke_security_group_egress(GroupId=g["GroupId"], IpPermissions=g["IpPermissionsEgress"])
    for g in groups:
        quiet(ec2.delete_security_group, GroupId=g["GroupId"])
    for t in ec2.describe_route_tables(Filters=f("vpc-id"))["RouteTables"]:
        if not any(a["Main"] for a in t["Associations"]):
            quiet(ec2.delete_route_table, RouteTableId=t["RouteTableId"])
    ec2.delete_vpc(VpcId=vpc)


def certificates():  # they have no name, only tags
    acm = c("acm")
    tags = lambda arn: (quiet(acm.list_tags_for_certificate, CertificateArn=arn) or {}).get("Tags", [])  # another run may delete one meanwhile
    return [a["CertificateArn"] for a in pages(acm, "list_certificates", "CertificateSummaryList") if any(t["Key"] == "run" and t["Value"].startswith(P) for t in tags(a["CertificateArn"]))]


def distributions():
    return [d["Id"] for p in c("cloudfront").get_paginator("list_distributions").paginate() for d in p["DistributionList"].get("Items", []) if ours(d["Comment"])]


def access_controls():
    return [d["Id"] for d in c("cloudfront").list_origin_access_controls()["OriginAccessControlList"].get("Items", []) if ours(d["Name"])]


named = lambda service, method, key, field=None, region=HOME, **kw: (lambda: [x if field is None else x[field] for x in pages(c(service, region), method, key, **kw) if ours((x if field is None else x[field]).split(":")[-1])])
KINDS = [  # group, name, how to list, how to delete. A group starts when the group before it is done.
    (1, "servers group", named("autoscaling", "describe_auto_scaling_groups", "AutoScalingGroups", "AutoScalingGroupName"), lambda n: c("autoscaling").delete_auto_scaling_group(AutoScalingGroupName=n, ForceDelete=True)),
    (1, "container cluster", named("ecs", "list_clusters", "clusterArns"), cluster_gone),
    (1, "load balancer", named("elbv2", "describe_load_balancers", "LoadBalancers", "LoadBalancerName"), lambda n: c("elbv2").delete_load_balancer(LoadBalancerArn=c("elbv2").describe_load_balancers(Names=[n])["LoadBalancers"][0]["LoadBalancerArn"])),
    (1, "trail", named("cloudtrail", "list_trails", "Trails", "Name"), lambda n: c("cloudtrail").delete_trail(Name=n)),
    (1, "archive", named("events", "list_archives", "Archives", "ArchiveName"), lambda n: c("events").delete_archive(ArchiveName=n)),
    (1, "distribution", distributions, distribution_gone),
    (1, "function", named("lambda", "list_functions", "Functions", "FunctionName"), lambda n: c("lambda").delete_function(FunctionName=n)),
    (1, "workflow", named("stepfunctions", "list_state_machines", "stateMachines", "stateMachineArn"), lambda n: c("stepfunctions").delete_state_machine(stateMachineArn=n)),
    (1, "topic", named("sns", "list_topics", "Topics", "TopicArn"), lambda n: c("sns").delete_topic(TopicArn=n)),
    (1, "queue", lambda: c("sqs").list_queues(QueueNamePrefix=P).get("QueueUrls", []), lambda n: c("sqs").delete_queue(QueueUrl=n)),
    (1, "table copy", named("dynamodb", "list_tables", "TableNames", None, COPY), lambda n: c("dynamodb", COPY).delete_table(TableName=n)),
    (2, "table", named("dynamodb", "list_tables", "TableNames"), lambda n: (quiet(c("dynamodb").update_table, TableName=n, DeletionProtectionEnabled=False) if c("dynamodb").describe_table(TableName=n)["Table"].get("DeletionProtectionEnabled") else None, c("dynamodb").delete_table(TableName=n))),
    (1, "alarm", named("cloudwatch", "describe_alarms", "MetricAlarms", "AlarmName"), lambda n: c("cloudwatch").delete_alarms(AlarmNames=[n])),
    (1, "parameter", lambda: [x["Name"] for x in c("ssm").describe_parameters(ParameterFilters=[{"Key": "Name", "Option": "Contains", "Values": [P]}])["Parameters"]], lambda n: c("ssm").delete_parameter(Name=n)),
    (1, "key name", lambda: [a["AliasName"] for a in pages(c("kms"), "list_aliases", "Aliases") if a["AliasName"].startswith("alias/" + P)], lambda n: c("kms").delete_alias(AliasName=n)),
    (2, "event bus", lambda: [b["Name"] for b in c("events").list_event_buses(NamePrefix=P)["EventBuses"]], bus_gone),
    (2, "event rule", lambda: [b["Name"] for b in c("events").list_rules(NamePrefix=P)["Rules"]], rule_gone),
    (2, "server", lambda: [i["InstanceId"] for r in c("ec2").describe_instances(Filters=[{"Name": "tag:Name", "Values": [P + "*"]}, {"Name": "instance-state-name", "Values": ["pending", "running", "stopping", "stopped"]}])["Reservations"] for i in r["Instances"]], lambda n: c("ec2").terminate_instances(InstanceIds=[n])),
    (2, "log group", named("logs", "describe_log_groups", "logGroups", "logGroupName"), lambda n: c("logs").delete_log_group(logGroupName=n)),
    (2, "bucket", lambda: [b["Name"] for b in c("s3").list_buckets()["Buckets"] if P in b["Name"]], lambda n: bucket_gone(n, c("s3").get_bucket_location(Bucket=n)["LocationConstraint"] or HOME)),
    (2, "key", keys, key_gone),
    (3, "target group", named("elbv2", "describe_target_groups", "TargetGroups", "TargetGroupName"), lambda n: c("elbv2").delete_target_group(TargetGroupArn=c("elbv2").describe_target_groups(Names=[n])["TargetGroups"][0]["TargetGroupArn"])),
    (3, "server template", named("ec2", "describe_launch_templates", "LaunchTemplates", "LaunchTemplateName"), lambda n: c("ec2").delete_launch_template(LaunchTemplateName=n)),
    (3, "container definition", named("ecs", "list_task_definitions", "taskDefinitionArns", familyPrefix="tftest"), lambda n: (c("ecs").deregister_task_definition(taskDefinition=n), c("ecs").delete_task_definitions(taskDefinitions=[n]))),
    (3, "access control", access_controls, oac_gone),
    (3, "instance profile", named("iam", "list_instance_profiles", "InstanceProfiles", "InstanceProfileName"), profile_gone),
    (3, "certificate", certificates, lambda n: c("acm").delete_certificate(CertificateArn=n)),
    (3, "address", lambda: tagged("elastic-ip", 0), lambda n: c("ec2").release_address(AllocationId=n)),
    (4, "role", named("iam", "list_roles", "Roles", "RoleName"), role_gone),
    (4, "network", lambda: tagged("vpc", 0), network_gone),
    (5, "policy", named("iam", "list_policies", "Policies", "PolicyName", Scope="Local"), lambda n: c("iam").delete_policy(PolicyArn=next(p["Arn"] for p in pages(c("iam"), "list_policies", "Policies", Scope="Local") if p["PolicyName"] == n))),
]


def look():
    with ThreadPoolExecutor(12) as pool:
        found = list(pool.map(lambda k: (k, k[2]()), KINDS))
    return [(k, x) for k, xs in found for x in xs]


def remove(item):
    kind, x = item
    print("deleting", kind[1], re.sub(r"\d{12}", "<account>", x))
    quiet(kind[3], x)


for turn in range(60 if mode == "delete" else 0):
    left = look()
    if not left:
        break
    for group in sorted({k[0] for k, _ in left}):
        with ThreadPoolExecutor(8) as pool:
            list(pool.map(remove, [i for i in left if i[0][0] == group]))
    time.sleep(10)
left = look()
for k, x in left:
    print("left:", k[1], re.sub(r"\d{12}", "<account>", x))
free = c("ec2").describe_volumes(Filters=[{"Name": "status", "Values": ["available"]}])["Volumes"]
if free:  # a disk of a server group has no tag that says which run made it, so a person has to decide
    print(f"look at these: {len(free)} disks without a server:", " ".join(v["VolumeId"] for v in free))
print(f"{P}: {len(left)} left in AWS")
sys.exit(1 if left else 0)
