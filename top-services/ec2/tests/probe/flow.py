import base64, boto3, json, os, re, sys, time
step, q = sys.argv[1], json.load(sys.stdin)
ec2, scaling = boto3.client("ec2"), boto3.client("autoscaling")


def group():
    return scaling.describe_auto_scaling_groups(AutoScalingGroupNames=[q["group"]])["AutoScalingGroups"][0]


def setting(text, name):
    m = re.search(name + r"=(\S+)", text)
    return m.group(1) if m else "unknown"


def start_script(version):
    data = ec2.describe_launch_template_versions(LaunchTemplateId=version["LaunchTemplateId"], Versions=[version["Version"]])
    text = data["LaunchTemplateVersions"][0]["LaunchTemplateData"].get("UserData", "")
    try:
        return base64.b64decode(text, validate=True).decode()
    except ValueError:
        return "not readable"


def one(values):
    return ", ".join(sorted(set(values)))


g = group()
if step == "kill":
    scaling.terminate_instance_in_auto_scaling_group(InstanceId=g["Instances"][0]["InstanceId"], ShouldDecrementDesiredCapacity=False)
elif step == "grow":
    scaling.set_desired_capacity(AutoScalingGroupName=q["group"], DesiredCapacity=4)
g = group()
if os.environ.get("ASK_REAL_AWS"):  # real servers need time to start; the simulator does it at once
    for _ in range(40):
        if [i["LifecycleState"] for i in g["Instances"]].count("InService") == g["DesiredCapacity"]:
            break
        time.sleep(6)
        g = group()
g["Instances"] = [i for i in g["Instances"] if i["LifecycleState"] == "InService"]  # one that is replaced stays in the list for minutes
ids = [i["InstanceId"] for i in g["Instances"]]
servers = [i for r in ec2.describe_instances(InstanceIds=ids)["Reservations"] for i in r["Instances"] if i["State"]["Name"] == "running"]
found = {"servers": f"{len(servers)} in {len(g['AvailabilityZones'])} zones"}  # the zones that the group uses
if step == "look":
    scripts = [start_script(i["LaunchTemplate"]) for i in g["Instances"]]
    found["release"] = one(setting(s, "RELEASE") for s in scripts)
    t = ec2.describe_launch_template_versions(LaunchTemplateId=g["LaunchTemplate"]["LaunchTemplateId"], Versions=[g["LaunchTemplate"]["Version"]])
    template = t["LaunchTemplateVersions"][0]["LaunchTemplateData"]
    found["metadata"] = "token needed" if template.get("MetadataOptions", {}).get("HttpTokens") == "required" else "open"
    disks = []
    for s in servers:
        for d in s["BlockDeviceMappings"]:
            v = ec2.describe_volumes(VolumeIds=[d["Ebs"]["VolumeId"]])["Volumes"][0]
            disks.append(("encrypted" if v["Encrypted"] else "readable") + (", deleted with the server" if d["Ebs"]["DeleteOnTermination"] else ", left over"))
    found["disks"] = one(disks)
    ways = []
    for s in servers:
        for sg in s["SecurityGroups"]:
            for r in ec2.describe_security_group_rules(Filters=[{"Name": "group-id", "Values": [sg["GroupId"]]}])["SecurityGroupRules"]:
                if not r["IsEgress"]:
                    who = "the balancer" if r.get("ReferencedGroupInfo", {}).get("GroupId") == q["balancer"] else r.get("CidrIpv4", "others")
                    ways.append(f"{r['FromPort']} from {who}")
    ports = {setting(s, "PORT") for s in scripts}
    found["way_in"] = one(ways) if all(w.split()[0] in ports for w in ways) else f"{one(ways)}, but the app listens on {one(ports)}"
print(json.dumps(found))
