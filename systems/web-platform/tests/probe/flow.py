"""Follows a request through the settings, from the address to the table, as AWS would send it."""
import boto3, json, sys
q = json.load(sys.stdin)
lb, ecs, ec2, db = (boto3.client(c) for c in ("elbv2", "ecs", "ec2", "dynamodb"))


def rules(group):
    """What may come in: a list of (from port, to port, source)."""
    out = []
    for r in ec2.describe_security_group_rules(Filters=[{"Name": "group-id", "Values": [group]}])["SecurityGroupRules"]:
        if not r["IsEgress"]:
            out.append((r["FromPort"], r["ToPort"], r.get("CidrIpv4") or r.get("ReferencedGroupInfo", {}).get("GroupId")))
    return out


def open_for(group, port, source):
    return any(a <= port <= b and s == source for a, b, s in rules(group))


def follow():
    if not open_for(balancer["SecurityGroups"][0], 443, "0.0.0.0/0"):
        return "443 closed"
    target = listeners[443]["DefaultActions"][0].get("TargetGroupArn")
    for s in services:
        for l in s["loadBalancers"]:
            if l["targetGroupArn"] == target:
                port, group = l["containerPort"], s["networkConfiguration"]["awsvpcConfiguration"]["securityGroups"][0]
                app = ecs.describe_task_definition(taskDefinition=s["taskDefinition"])["taskDefinition"]["containerDefinitions"][0]
                env = {e["name"]: e["value"] for e in app["environment"]}
                if port not in [p["containerPort"] for p in app["portMappings"]] or env["PORT"] != str(port):
                    return f"443 > balancer > nobody listens on {port}"
                if not open_for(group, port, balancer["SecurityGroups"][0]):
                    return f"443 > balancer > port {port} closed"
                tables = db.list_tables()["TableNames"]
                return f"443 > balancer > app:{port} > " + (f"table {env['TABLE']}" if env["TABLE"] in tables else "no such table")
    return "443 > balancer > no containers"


balancer = next(b for b in lb.describe_load_balancers()["LoadBalancers"] if b["DNSName"] == q["address"])
listeners = {l["Port"]: l for l in lb.describe_listeners(LoadBalancerArn=balancer["LoadBalancerArn"])["Listeners"]}
services = []
for cluster in ecs.list_clusters()["clusterArns"]:  # an account may have more than one
    names = ecs.list_services(cluster=cluster)["serviceArns"]
    services += ecs.describe_services(cluster=cluster, services=names)["services"] if names else []
ours = {g["TargetGroupArn"] for g in lb.describe_target_groups(LoadBalancerArn=balancer["LoadBalancerArn"])["TargetGroups"]}
services = [s for s in services if ours & {l["targetGroupArn"] for l in s["loadBalancers"]}]
net = services[0]["networkConfiguration"]["awsvpcConfiguration"]
first = listeners[80]["DefaultActions"][0]
direct = any(s == "0.0.0.0/0" for _, _, s in rules(net["securityGroups"][0])) or set(net["subnets"]) != set(q["private"].split(","))
print(json.dumps({
    "http": "redirect to " + first["RedirectConfig"]["Protocol"] if first["Type"] == "redirect" else first["Type"],
    "way": follow(),
    "direct": "open" if direct else "closed",
}))
