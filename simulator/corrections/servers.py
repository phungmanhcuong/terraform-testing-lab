"""EC2, server groups and load balancers"""
import json, random, re, uuid
from datetime import datetime, timedelta, timezone

from moto.autoscaling.models import FakeAutoScalingGroup, InstanceState
from moto.ec2.models.instances import Instance, InstanceBackend

from corrections.iam import fixed
from layer import ACCOUNT, Refuse, after, backend, before, instead, now
from people import ME

MANAGED = {"Managed": False, "HiddenByDefault": False}
DHCP = {}


# -- networks
def hexid(kind):
    return f"{kind}-{uuid.uuid4().hex[:17]}"


def zone_id(call, zone):
    z = next((z for z in backend("ec2", call.region).describe_availability_zones() if z.name == zone), None)
    return z.zone_id if z else None


@after("ec2", "CreateSubnet", "DescribeSubnets")
def subnets(call):
    one = call.operation == "CreateSubnet"
    for s in [call.answer["Subnet"]] if one else call.answer["Subnets"]:
        s["MapCustomerOwnedIpOnLaunch"] = s["EnableDns64"] = False
        if not one:
            s["BlockPublicAccessStates"] = {"InternetGatewayBlockMode": "off"}


@after("ec2", "CreateVpc", "DescribeVpcs")
def vpcs(call):
    one = call.operation == "CreateVpc"
    for v in [call.answer["Vpc"]] if one else call.answer["Vpcs"]:
        if v.get("DhcpOptionsId") == "default":
            v["DhcpOptionsId"] = DHCP.setdefault(call.region, hexid("dopt"))
        if one:
            v["State"] = "pending"
        else:
            v["BlockPublicAccessStates"] = {"InternetGatewayBlockMode": "off"}
            if not v.get("Ipv6CidrBlockAssociationSet"):
                v.pop("Ipv6CidrBlockAssociationSet", None)


@after("ec2", "CreateRouteTable", "DescribeRouteTables")
def routes(call):
    one = call.operation == "CreateRouteTable"
    for t in [call.answer["RouteTable"]] if one else call.answer["RouteTables"]:
        t.setdefault("PropagatingVgws", [])
    if one and call.params.get("ClientToken"):
        call.answer["ClientToken"] = call.params["ClientToken"]


@after("ec2", "AllocateAddress", "DescribeAddresses")
def addresses(call):
    for a in [call.answer] if call.operation == "AllocateAddress" else call.answer["Addresses"]:
        a.update(PublicIpv4Pool="amazon", NetworkBorderGroup=call.region)
        for k in ("InstanceId", "NetworkInterfaceId"):
            if not a.get(k):
                a.pop(k, None)


@after("ec2", "DescribeAddressesAttribute")
def names_of_addresses(call):
    call.answer["Addresses"] = [a for a in call.answer["Addresses"] if a.get("PtrRecord")]


def missing(call, name, kind, words):
    """AWS names the first ID that does not exist. Moto writes a Python set into the message."""
    known = {"sg": lambda ec2: {g.id for v in ec2.groups.values() for g in v.values()}, "vpc": lambda ec2: set(ec2.vpcs),
             "vol": lambda ec2: set(ec2.volumes)}[kind](call.state())
    for x in call.params.get(name) or []:
        if x not in known:
            raise Refuse(words[0], words[1].format(x), 400)


before("ec2", "DescribeSecurityGroups")(lambda c: missing(c, "GroupIds", "sg", ("InvalidGroup.NotFound", "The security group '{}' does not exist")))
before("ec2", "DescribeVpcs")(lambda c: missing(c, "VpcIds", "vpc", ("InvalidVpcID.NotFound", "The vpc ID '{}' does not exist")))
before("ec2", "DescribeVolumes")(lambda c: missing(c, "VolumeIds", "vol", ("InvalidVolume.NotFound", "The volume '{}' does not exist.")))


# -- firewalls
def group(call, gid):
    return next((g for v in call.state().groups.values() for g in v.values() if g.id == gid), None)


@after("ec2", "CreateSecurityGroup")
def tags_of_group(call):
    tags = [t for s in call.params.get("TagSpecifications") or [] for t in s.get("Tags", [])]
    if tags:
        call.answer["Tags"] = tags


@after("ec2", "DescribeSecurityGroups")
def groups(call):
    for g in call.answer["SecurityGroups"]:
        if not g.get("Tags"):
            g.pop("Tags", None)
        if g["GroupName"] == "default" and not g.get("IpPermissions"):
            g["IpPermissions"] = [{"IpProtocol": "-1", "UserIdGroupPairs": [{"UserId": ACCOUNT, "GroupId": g["GroupId"]}], "IpRanges": [], "Ipv6Ranges": [], "PrefixListIds": []}]


@after("ec2", "AuthorizeSecurityGroupIngress", "AuthorizeSecurityGroupEgress", "DescribeSecurityGroupRules")
def rules(call):
    for r in call.answer.get("SecurityGroupRules", []):
        r["GroupOwnerId"] = ACCOUNT
        r["SecurityGroupRuleArn"] = f"arn:aws:ec2:{call.region}:{ACCOUNT}:security-group-rule/{r['SecurityGroupRuleId']}"
        if not r.get("Description"):
            said = [SAID[r["SecurityGroupRuleId"]]] if r["SecurityGroupRuleId"] in SAID else [x.get("Description") for p in call.params.get("IpPermissions") or [] for k in ("IpRanges", "UserIdGroupPairs", "Ipv6Ranges", "PrefixListIds") for x in p.get(k) or []]
            if said and said[0]:
                r["Description"] = SAID[r["SecurityGroupRuleId"]] = said[0]


REVOKED, SAID = {}, {}


@before("ec2", "RevokeSecurityGroupEgress", "RevokeSecurityGroupIngress")
def rule_must_exist(call):
    """AWS refuses to take away a rule that is not there, and answers with the rules it took away."""
    out, g = call.operation.endswith("Egress"), group(call, call.params.get("GroupId"))
    if g is None:
        return
    have = [r for r in (g.egress_rules if out else g.ingress_rules)]
    gone, ids = [], call.params.get("SecurityGroupRuleIds") or []
    port = lambda v, proto: -1 if str(proto) == "-1" or v is None else int(v)
    for r in have:
        cidrs = [r.ip_range["CidrIp"]] if r.ip_range.get("CidrIp") else []
        six = [r.ip_range["CidrIpv6"]] if r.ip_range.get("CidrIpv6") else []
        pairs = [r.source_group["GroupId"]] if r.source_group.get("GroupId") else []
        for p in call.params.get("IpPermissions") or []:
            if str(p.get("IpProtocol")) != str(r.ip_protocol) or port(p.get("FromPort"), r.ip_protocol) != port(r.from_port, r.ip_protocol):
                continue
            hit = ({x["CidrIp"] for x in p.get("IpRanges") or []} & set(cidrs) or {x["CidrIpv6"] for x in p.get("Ipv6Ranges") or []} & set(six)
                   or {x.get("GroupId") for x in p.get("UserIdGroupPairs") or []} & set(pairs))
            if hit:
                gone.append((r, next(iter(hit))))
        if r.id in ids:
            gone.append((r, (pairs or six or cidrs)[0]))
    if not have and not gone and call.params.get("IpPermissions") is None and not ids:
        return
    if not gone:
        raise Refuse("InvalidPermission.NotFound", "The specified rule does not exist in this security group.", 400)
    REVOKED[id(call)] = [{"SecurityGroupRuleId": r.id, "GroupId": g.id, "IsEgress": out, "IpProtocol": str(r.ip_protocol), "FromPort": port(r.from_port, r.ip_protocol),
                          "ToPort": port(r.to_port, r.ip_protocol), **({"Description": d} if (d := described(r)) else {}),
                          **({"ReferencedGroupId": x} if str(x).startswith("sg-") else {"CidrIpv6": x} if ":" in str(x) else {"CidrIpv4": x})} for r, x in gone]


def described(r):
    return r.ip_range.get("Description") or r.source_group.get("Description") or SAID.get(r.id)


@after("ec2", "RevokeSecurityGroupEgress", "RevokeSecurityGroupIngress")
def revoked(call):
    call.answer.update(Return=True, RevokedSecurityGroupRules=REVOKED.pop(id(call), []))


@after("ec2", "DeleteSecurityGroup")
def group_deleted(call):
    call.answer.update(Return=True, GroupId=call.params["GroupId"])


# -- templates
def template(t):
    t["CreatedBy"], t["Operator"] = ME, {"Managed": False}


@after("ec2", "CreateLaunchTemplate", "DeleteLaunchTemplate", "ModifyLaunchTemplate")
def one_template(call):
    t = call.answer["LaunchTemplate"]
    template(t)
    if call.operation == "DeleteLaunchTemplate":
        t.setdefault("CreateTime", MADE.get(t["LaunchTemplateId"], now()))
        t.setdefault("LatestVersionNumber", LATEST.get(t["LaunchTemplateId"], 1))
    else:
        MADE[t["LaunchTemplateId"]], LATEST[t["LaunchTemplateId"]] = t["CreateTime"], t["LatestVersionNumber"]


MADE, LATEST = {}, {}


@after("ec2", "DescribeLaunchTemplates")
def templates(call):
    for t in call.answer["LaunchTemplates"]:
        template(t)
        MADE[t["LaunchTemplateId"]], LATEST[t["LaunchTemplateId"]] = t["CreateTime"], t["LatestVersionNumber"]


@after("ec2", "CreateLaunchTemplateVersion", "DescribeLaunchTemplateVersions")
def template_versions(call):
    for v in call.answer.get("LaunchTemplateVersions") or [call.answer["LaunchTemplateVersion"]]:
        template(v)
        specs = [s for s in v["LaunchTemplateData"].get("TagSpecifications", []) if s.get("ResourceType") != "launch-template"]
        if specs:
            v["LaunchTemplateData"]["TagSpecifications"] = specs
        else:  # tags of the template itself are no part of its content; moto keeps them there, and a second apply then finds a change
            v["LaunchTemplateData"].pop("TagSpecifications", None)


# -- images
@after("ec2", "DescribeImages")
def images(call):
    """The catalogue of moto knows names and IDs of the Amazon Linux images, but not their disks."""
    for i in call.answer["Images"]:
        if not (i.get("Name") or "").startswith("al2023-ami"):
            continue
        for d in i["BlockDeviceMappings"]:
            if d["DeviceName"] == i["RootDeviceName"]:
                d["Ebs"].update(DeleteOnTermination=True, Encrypted=False, Iops=3000, Throughput=125, VolumeSize=2 if "minimal" in i["Name"] else 8, VolumeType="gp3",
                                SnapshotId=SNAPSHOTS.setdefault(i["ImageId"], d["Ebs"].get("SnapshotId") or hexid("snap")))
        made = datetime.strptime(i["Name"].split(".")[2], "%Y%m%d") if i["Name"].split(".")[2].isdigit() else now()
        for k in ("KernelId", "RamdiskId", "ProductCodes", "Platform", "Tags"):
            i.pop(k, None)
        i.update(BootMode="uefi-preferred" if i["Architecture"] == "x86_64" else "uefi", EnaSupport=True, SriovNetSupport="simple", ImdsSupport="v2.0", FreeTierEligible=True,
                 PlatformDetails="Linux/UNIX", UsageOperation="RunInstances", ImageLocation="amazon/" + i["Name"], ImageOwnerAlias="amazon", RootDeviceType="ebs",
                 VirtualizationType="hvm", Hypervisor="xen", CreationDate=made.strftime("%Y-%m-%dT%H:%M:%S.000Z"), SourceImageId=SOURCES.setdefault(i["ImageId"], hexid("ami")),
                 SourceImageRegion="us-west-2", DeprecationTime=(made + timedelta(days=90)).strftime("%Y-%m-%dT%H:%M:%S.000Z"),
                 ScanResults={"FindingScanDate": now().replace(hour=0, minute=0, second=0, microsecond=0)})


SOURCES = {}


# -- servers
def setup_root(self):
    """The first disk has the name that the image gives it."""
    image = next(iter(self.ec2_backend.describe_images(ami_ids=[self.image_id])), None)
    kind = "gp3" if image is not None and (image.name or "").startswith("al20") else "gp2"  # the image decides
    volume = self.ec2_backend.create_volume(size=8, zone_name=self._placement.zone, volume_type=kind)
    self.ec2_backend.attach_volume(volume.id, self.id, self.root_device_name, True)


def add_disk(self, size, device_path, snapshot_id, encrypted, delete_on_termination, kms_key_id, volume_type):
    """A setting for the first disk changes this disk. Moto adds a second one."""
    if device_path in self.block_device_mapping:
        old = self.block_device_mapping[device_path].volume_id
        self.ec2_backend.detach_volume(old, self.id, device_path)
        self.ec2_backend.delete_volume(old)
    _add_disk(self, size or 8, device_path, snapshot_id, encrypted, delete_on_termination, kms_key_id, volume_type)


_add_disk, Instance.add_block_device, Instance.setup_defaults = Instance.add_block_device, add_disk, setup_root


def spread(self, count_needed, propagated_tags):
    """AWS spreads the servers of a group over its subnets. Moto puts all into the first one."""
    if not self.vpc_zone_identifier or self.launch_config:
        return _replace(self, count_needed, propagated_tags)
    whole, ec2 = self.vpc_zone_identifier, self.autoscaling_backend.ec2_backend
    used, wanted = [i.instance.subnet_id for i in self.active_instances()], {}
    for _ in range(count_needed):
        subnet = min(whole.split(","), key=used.count)
        used.append(subnet)
        wanted[subnet] = wanted.get(subnet, 0) + 1
    for subnet, n in wanted.items():  # servers in the same subnet are started together
        zones, self.availability_zones = self.availability_zones, [ec2.get_subnet(subnet).availability_zone]
        self.vpc_zone_identifier = subnet
        try:
            _replace(self, n, propagated_tags)
        finally:
            self.vpc_zone_identifier, self.availability_zones = whole, zones


_replace, FakeAutoScalingGroup.replace_autoscaling_group_instances = FakeAutoScalingGroup.replace_autoscaling_group_instances, spread


def data_of(i):
    """The template from which a server was started."""
    g = getattr(i, "autoscaling_group", None)
    if g is not None and g.ec2_launch_template:
        return g, g.ec2_launch_template, str(FIRST_VERSION.setdefault(i.id, version_of(g)))
    return g, None, None


FIRST_VERSION = {}


def version_of(g):
    v = str(g.launch_template_version)
    t = g.ec2_launch_template
    return {"$Latest": t.latest_version_number, "$Default": t.default_version_number}.get(v, v)


CPUS = {"nano": 2, "micro": 2, "small": 2, "medium": 2, "large": 2, "xlarge": 4, "2xlarge": 8}


@after("ec2", "DescribeInstances", "RunInstances")
def instances(call):
    ec2 = call.state()
    for r in call.answer.get("Reservations") or [call.answer]:
        r["Groups"] = []
        for i in r.get("Instances", []):
            real = ec2.get_instance(i["InstanceId"])
            g, t, version = data_of(real)
            if g is not None:
                r["RequesterId"] = "661627717883"
            image = next(iter(ec2.describe_images(ami_ids=[i["ImageId"]])), None)
            nitro = not i["InstanceType"].startswith(("t2", "m4", "c4", "m3"))
            for k in ("KernelId", "KeyName", "RamdiskId", "Platform", "InstanceLifecycle", "SriovNetSupport", "StateReason"):
                if not i.get(k) or k in ("KernelId", "SriovNetSupport") or k == "StateReason" and not i[k].get("Code"):
                    i.pop(k, None)
            i.update(EnaSupport=True, ProductCodes=[], SourceDestCheck=True, PlatformDetails="Linux/UNIX", UsageOperation="RunInstances", UsageOperationUpdateTime=i["LaunchTime"],
                     Operator=dict(MANAGED), SecondaryInterfaces=[], CapacityReservationSpecification={"CapacityReservationPreference": "open"},
                     CpuOptions={"CoreCount": CPUS.get(i["InstanceType"].split(".")[-1], 2) // 2, "ThreadsPerCore": 2}, EnclaveOptions={"Enabled": False},
                     HibernationOptions={"Configured": False}, MaintenanceOptions={"AutoRecovery": "default", "RebootMigration": "default"},
                     NetworkPerformanceOptions={"BandwidthWeighting": "default"}, StateTransitionReason=i.get("StateTransitionReason") or "",
                     PrivateDnsNameOptions={"HostnameType": "ip-name", "EnableResourceNameDnsARecord": False, "EnableResourceNameDnsAAAARecord": False},
                     Monitoring={"State": "disabled"}, RootDeviceType="ebs", VirtualizationType="hvm", Hypervisor="xen")
            i.setdefault("ClientToken", "")
            if g is not None:
                i["ClientToken"] = TOKENS.setdefault(i["InstanceId"], str(uuid.uuid4()))
            if image is not None and "al2023" in (image.name or ""):
                i["BootMode"] = "uefi-preferred"
            if nitro and "BootMode" in i:
                i["CurrentInstanceBootMode"] = "uefi"
            i["Architecture"] = getattr(image, "architecture", None) or i.get("Architecture", "x86_64")
            i["Placement"] = {"AvailabilityZone": i["Placement"]["AvailabilityZone"], "AvailabilityZoneId": zone_id(call, i["Placement"]["AvailabilityZone"]),
                              "GroupName": i["Placement"].get("GroupName") or "", "Tenancy": i["Placement"].get("Tenancy") or "default"}
            if t is not None:
                d = t.get_version(version).data
                m = d.get("MetadataOptions") or {}
                i["MetadataOptions"] = {"State": "applied", "HttpTokens": m.get("HttpTokens", "optional"), "HttpPutResponseHopLimit": int(m.get("HttpPutResponseHopLimit", 1)),
                                        "HttpEndpoint": m.get("HttpEndpoint", "enabled"), "HttpProtocolIpv6": "disabled", "InstanceMetadataTags": m.get("InstanceMetadataTags", "disabled")}
                profile = (d.get("IamInstanceProfile") or {}).get("Name")
                if profile:
                    p = next((p for p in backend("iam").instance_profiles.values() if p.name == profile), None)
                    i["IamInstanceProfile"] = {"Arn": p.arn if p else f"arn:aws:iam::{ACCOUNT}:instance-profile/{profile}", "Id": fixed("AIPA", profile)}
                tags = [x for x in i.get("Tags", []) if not x["Key"].startswith("aws:ec2launchtemplate")]
                i["Tags"] = [*tags, {"Key": "aws:ec2launchtemplate:id", "Value": t.id}, {"Key": "aws:ec2launchtemplate:version", "Value": version}]
            public = bool(i.get("PublicIpAddress"))
            vpc = ec2.vpcs.get(i.get("VpcId"))
            names = str(getattr(vpc, "enable_dns_hostnames", "false")).lower() == "true"
            if not public or not names:
                i["PublicDnsName"] = ""
            if i.get("PrivateIpAddress"):
                i["PrivateDnsName"] = "ip-" + i["PrivateIpAddress"].replace(".", "-") + (".ec2.internal" if call.region == "us-east-1" else f".{call.region}.compute.internal")
            for d in i.get("BlockDeviceMappings", []):
                d["Ebs"].update(EbsCardIndex=0, TrimState="disabled")
            for n in i.get("NetworkInterfaces", []):
                interface(n, i, public)


TOKENS = {}


def interface(n, i, public):
    n["Attachment"].update(DeleteOnTermination=True, NetworkCardIndex=0)
    n.update(Description="", Operator={"Managed": False}, InterfaceType="interface", SourceDestCheck=True)
    n.setdefault("Ipv6Addresses", [])
    for a in n.get("PrivateIpAddresses", []):
        if not public:
            a.pop("Association", None)
        a.pop("PrivateDnsName", None)
    if not public:
        n.pop("Association", None)
    n.pop("PrivateDnsName", None)


@after("ec2", "DescribeVolumes")
def volumes(call):
    for v in call.answer["Volumes"]:
        zone = v["AvailabilityZone"]
        size, kind = v["Size"], v.get("VolumeType") or "gp2"
        v.update(AvailabilityZoneId=zone_id(call, zone), VolumeType=kind, MultiAttachEnabled=False, Operator=dict(MANAGED), OwnerId=ACCOUNT, TrimOnAttach="disabled",
                 VolumeArn=f"arn:aws:ec2:{call.region}:{ACCOUNT}:volume/{v['VolumeId']}")
        if kind == "gp3":
            v.update(Iops=v.get("Iops") or 3000, Throughput=v.get("Throughput") or 125)
        elif kind == "gp2":
            v["Iops"] = min(16000, max(100, 3 * size))
        if v.get("Encrypted") and not v.get("KmsKeyId"):
            v["KmsKeyId"] = f"arn:aws:kms:{call.region}:{ACCOUNT}:key/{EBS_KEY.setdefault(call.region, str(uuid.uuid4()))}"
        if not v.get("SnapshotId"):
            v["SnapshotId"] = snapshot(call, v)
        if not v.get("Tags"):
            v.pop("Tags", None)
        for a in v.get("Attachments", []):
            a.update(EbsCardIndex=0, TrimState="disabled", AvailabilityZone=zone, AvailabilityZoneId=zone_id(call, zone))
            i = next((i for i in call.state().all_instances() if i.id == a.get("InstanceId")), None)
            if i is not None and a["Device"] in i.block_device_mapping:
                a["DeleteOnTermination"] = bool(i.block_device_mapping[a["Device"]].delete_on_termination)


EBS_KEY, SNAPSHOTS = {}, {}


def snapshot(call, v):
    """The first disk of a server is a copy of the disk of its image. Other disks are empty."""
    for a in v.get("Attachments", []):
        i = next((i for i in call.state().all_instances() if i.id == a.get("InstanceId")), None)
        if i is not None and a["Device"] == i.root_device_name:
            return SNAPSHOTS.setdefault(i.image_id, hexid("snap"))
    return ""


@before("ec2", "GetInstanceUefiData")
def wrong_kind(call):
    i = call.params["InstanceId"]
    if not i.startswith("i-"):
        raise Refuse("InvalidInstanceID.Malformed", f"The instance ID '{i}' is malformed", 400)


ENDED = []


@before("elbv2", "DeleteLoadBalancer")
def balancer_ends(call):
    b = call.state().load_balancers.get(call.params["LoadBalancerArn"])
    if b is not None and b.subnets:
        ec2 = backend("ec2", call.region)
        subnet = b.subnets[0] if hasattr(b.subnets[0], "cidr_block") else ec2.get_subnet(b.subnets[0])
        ip, link = f"3.{random.randrange(1, 255)}.{random.randrange(1, 255)}.{random.randrange(1, 255)}", None
        link = {"AllocationId": hexid("eipalloc"), "AssociationId": hexid("eipassoc"), "IpOwnerId": ACCOUNT, "PublicDnsName": "", "PublicIp": ip}
        inside = subnet.cidr_block.rsplit(".", 1)[0] + ".20"
        ENDED.append((now(), {
            "Association": link, "Attachment": {"AttachTime": now(), "AttachmentId": hexid("eni-attach"), "DeleteOnTermination": False, "DeviceIndex": 1, "NetworkCardIndex": 0,
                                                "InstanceOwnerId": "amazon-elb", "Status": "attached"},
            "AvailabilityZone": subnet.availability_zone, "AvailabilityZoneId": zone_id(call, subnet.availability_zone), "ConnectionTrackingConfiguration": {"TcpEstablishedTimeout": 4060},
            "Description": "ELB " + b.arn.split(":loadbalancer/")[-1], "Groups": [{"GroupId": g, "GroupName": getattr(group_by_id(ec2, g), "name", "")} for g in b.security_groups],
            "InterfaceType": "interface", "Ipv6Addresses": [], "MacAddress": "0a:ff:" + ":".join(uuid.uuid4().hex[i:i + 2] for i in (0, 2, 4, 6)), "NetworkInterfaceId": hexid("eni"),
            "OwnerId": ACCOUNT, "PublicDnsName": "", "PrivateIpAddress": inside, "PrivateIpAddresses": [{"Association": link, "Primary": True, "PrivateIpAddress": inside}],
            "RequesterId": "amazon-elb", "RequesterManaged": True, "SourceDestCheck": True, "Status": "in-use", "SubnetId": subnet.id, "TagSet": [], "VpcId": subnet.vpc_id,
            "Operator": dict(MANAGED)}))


def group_by_id(ec2, gid):
    return next((g for v in ec2.groups.values() for g in v.values() if g.id == gid), None)


@after("ec2", "DescribeNetworkInterfaces")
def cards_of_ended_balancers(call):
    """The network cards of a load balancer stay for some seconds (3 to 18 on real AWS) and block its firewall and network.
    First they are attached, then they are detached, then they are there alone, then they are gone."""
    for since, card in ENDED:
        age, c = (now() - since).total_seconds(), {k: v for k, v in card.items()}
        if age >= 8:
            continue
        if age >= 5:
            c.pop("Attachment")
            c["Status"] = "available"
        elif age >= 3:
            c["Attachment"] = {**c["Attachment"], "Status": "detaching"}
        have = {"description": [c["Description"]], "group-id": [g["GroupId"] for g in c["Groups"]], "subnet-id": [c["SubnetId"]], "vpc-id": [c["VpcId"]], "status": [c["Status"]],
                "attachment.instance-owner-id": [c["Attachment"]["InstanceOwnerId"]] if "Attachment" in c else [], "network-interface-id": [c["NetworkInterfaceId"]]}
        if all(set(f["Values"]) & set(have.get(f["Name"], [])) for f in call.params.get("Filters") or []):
            call.answer["NetworkInterfaces"].append(c)


@before("ec2", "DescribeNetworkInterfaces")
def cards_of_ended_servers(call):
    """The network card of a server goes away with it."""
    ec2 = call.state()
    for i in list(ec2.all_instances()):
        if i._state.name == "terminated":
            for n in i.nics.values():
                ec2.enis.pop(n.id, None)


# -- groups of servers
POLICY, ACTIVITIES, SEEN = {}, {}, {}


def when(t=None):
    return (t or now()).strftime("%Y-%m-%dT%H:%M:%SZ")


def details(call, i):
    zone = i.placement.zone
    return json.dumps({"Subnet ID": i.subnet_id, "Availability Zone": zone, "Availability Zone ID": zone_id(call, zone)}, separators=(",", ":"))


def note_new(call, g, cause):
    """Every start of a server is an activity of the group."""
    for s in g.instance_states:
        if s.instance.id not in SEEN:
            SEEN[s.instance.id] = True
            version_of_server = data_of(s.instance)
            ACTIVITIES.setdefault(g.name, []).insert(0, {
                "ActivityId": str(uuid.uuid4()), "AutoScalingGroupName": g.name, "Description": f"Launching a new EC2 instance: {s.instance.id}", "Cause": cause,
                "StartTime": now(), "EndTime": now().replace(microsecond=0), "StatusCode": "Successful", "Progress": 100, "Details": details(call, s.instance), "AutoScalingGroupARN": g.arn})


GRACE = {}


def processors(ec2, size):
    kind = next((t for t in ec2.describe_instance_types() if t.get("InstanceType") == size), {})
    return (kind.get("ProcessorInfo") or {}).get("SupportedArchitectures") or []


def mismatch(call, size, image_id):
    """'x86_64' and so on, if this size of server has another processor than the image needs."""
    ec2 = backend("ec2", call.region)
    image = next(iter([i for i in ec2.amis.values() if i.id == image_id]), None)
    can = processors(ec2, size)
    if image is not None and can and image.architecture not in can:
        return can[0], image.architecture


@before("autoscaling", "CreateAutoScalingGroup", "UpdateAutoScalingGroup")
def processor_fits(call):
    t = call.params.get("LaunchTemplate") or {}
    ec2 = backend("ec2", call.region)
    real = next((x for x in ec2.launch_templates.values() if t and (x.id == t.get("LaunchTemplateId") or x.name == t.get("LaunchTemplateName"))), None)
    if real is None:
        return
    d = real.get_version(t.get("Version") or "$Default").data
    wrong = mismatch(call, d.get("InstanceType"), d.get("ImageId"))
    if wrong:
        raise Refuse("ValidationError", f"You must use a valid fully-formed launch template. The architecture '{wrong[0]}' of the specified instance type does not match the architecture "
                     f"'{wrong[1]}' of the specified AMI. Specify an instance type and an AMI that have matching architectures, and try again. "
                     "You can use 'describe-instance-types' or 'describe-images' to discover the architecture of the instance type or AMI.", 400)


@before("autoscaling", "CreateAutoScalingGroup", "SetDesiredCapacity", "UpdateAutoScalingGroup")
def as_it_was(call):
    p = call.params
    g = call.state().autoscaling_groups.get(p["AutoScalingGroupName"])
    call.was = (g.desired_capacity, [s.instance for s in g.instance_states]) if g else (0, [])
    if p.get("HealthCheckGracePeriod") is not None:
        GRACE[call.region, p["AutoScalingGroupName"]] = int(p["HealthCheckGracePeriod"])


@after("autoscaling", "CreateAutoScalingGroup", "SetDesiredCapacity", "UpdateAutoScalingGroup")
def started(call):
    g = call.state().autoscaling_groups.get(call.params["AutoScalingGroupName"])
    if g:
        old, there = call.was[0], {s.instance.id for s in g.instance_states}
        for i in [i for i in call.was[1] if i.id not in there]:  # a smaller group: some servers go
            LEAVING.setdefault(g.name, []).append((i, now()))
            word = f"a user request update of AutoScalingGroup constraints to min: {g.min_size}, max: {g.max_size}, desired: {g.desired_capacity}" if call.operation == "UpdateAutoScalingGroup" else "a user request explicitly set group desired capacity"
            ACTIVITIES.setdefault(g.name, []).insert(0, {
                "ActivityId": str(uuid.uuid4()), "AutoScalingGroupName": g.name, "Description": f"Terminating EC2 instance: {i.id} - Waiting For ELB Connection Draining.",
                "Cause": f"At {when()} {word} changing the desired capacity from {old} to {g.desired_capacity}.  At {when()} an instance was taken out of service in response to a "
                         f"difference between desired and actual capacity, shrinking the capacity from {old} to {g.desired_capacity}.  At {when()} instance {i.id} was selected for termination.",
                "StartTime": now(), "StatusCode": "WaitingForELBConnectionDraining", "Progress": 50, "Details": details(call, i), "AutoScalingGroupARN": g.arn})
        n = g.desired_capacity
        first = call.operation == "CreateAutoScalingGroup"
        note_new(call, g, f"At {when()} a user request {'created an AutoScalingGroup changing' if first else 'explicitly set group desired capacity changing'} the desired capacity from {old} to {n}.  "
                          f"At {when()} an instance was started in response to a difference between desired and actual capacity, increasing the capacity from {old} to {n}.")


@before("autoscaling", "TerminateInstanceInAutoScalingGroup")
def remember(call):
    i = call.state().ec2_backend.get_instance(call.params["InstanceId"])
    call.ended = i, details(call, i)


@after("autoscaling", "TerminateInstanceInAutoScalingGroup")
def ended(call):
    i, text = call.ended
    a = call.answer["Activity"]
    a.pop("EndTime", None)
    a.update(Cause=f"At {when()} instance {i.id} was taken out of service in response to a user request.", Details=text, Progress=0, StatusCode="InProgress")
    g = i.autoscaling_group
    LEAVING.setdefault(g.name, []).append((i, now()))
    note_new(call, g, f"At {when()} an instance was launched in response to an unhealthy instance needing to be replaced.")


LEAVING = {}


@instead("autoscaling", "DescribeScalingActivities")
def activities(call):
    """A new server is announced, started, and in service after about 12 seconds."""
    out = []
    for a in ACTIVITIES.get(call.params.get("AutoScalingGroupName"), []):
        age = (now() - a["StartTime"]).total_seconds()
        if a["Description"].startswith("Launching") and age < 12:
            a = {k: v for k, v in a.items() if k != "EndTime"} | ({"StatusCode": "PreInService", "Progress": 30} if age < 9 else {"StatusCode": "InProgress", "Progress": 50})
        out.append(a)
    return {"Activities": out}


@after("autoscaling", "DescribeAutoScalingGroups")
def scaling_groups(call):
    for g in call.answer["AutoScalingGroups"]:
        real = call.state().autoscaling_groups[g["AutoScalingGroupName"]]
        g["HealthCheckGracePeriod"] = GRACE.get((call.region, g["AutoScalingGroupName"]), 0)
        if not g.get("CapacityRebalance"):
            g.pop("CapacityRebalance", None)
        g.update(AvailabilityZoneIds=[zone_id(call, z) for z in g["AvailabilityZones"]], AvailabilityZoneDistribution={"CapacityDistributionStrategy": "balanced-best-effort"},
                 CapacityReservationSpecification={"CapacityReservationPreference": "default"},
                 InstanceLifecyclePolicy={"RetentionTriggers": {"TerminateHookAbandon": "terminate"}},
                 TrafficSources=[{"Identifier": a, "Type": "elbv2"} for a in g.get("TargetGroupARNs", [])])
        elb = backend("elbv2", call.region)
        drain = max([int(elb.target_groups[a].attributes.get("deregistration_delay.timeout_seconds", 300)) for a in g.get("TargetGroupARNs", []) if a in elb.target_groups], default=0)
        for i in [i for i, since in LEAVING.get(g["AutoScalingGroupName"], []) if now() < since + timedelta(seconds=drain + 45)]:  # between 22 and 58 on real AWS
            g["Instances"].append({"InstanceId": i.id, "InstanceType": i.instance_type, "AvailabilityZone": i.placement.zone, "LifecycleState": "Terminating", "HealthStatus": "Healthy",
                                   "ProtectedFromScaleIn": False, "LaunchTemplate": {"LaunchTemplateId": real.ec2_launch_template.id, "LaunchTemplateName": real.ec2_launch_template.name}})
        for i in g["Instances"]:
            _, t, version = data_of(real.autoscaling_backend.ec2_backend.get_instance(i["InstanceId"]))
            i["AvailabilityZoneId"] = zone_id(call, i["AvailabilityZone"])
            if t is not None:
                i["LaunchTemplate"]["Version"] = version


@after("autoscaling", "PutScalingPolicy")
def policy(call):
    p = call.params
    key, name = (p["AutoScalingGroupName"], p["PolicyName"]), p["AutoScalingGroupName"]
    alarms = []
    if p.get("PolicyType") == "TargetTrackingScaling":
        if key not in POLICY:
            POLICY[key] = [f"TargetTracking-{name}-Alarm{x}-{uuid.uuid4()}" for x in ("High", "Low")]
        alarms = [{"AlarmName": a, "AlarmARN": f"arn:aws:cloudwatch:{call.region}:{ACCOUNT}:alarm:{a}"} for a in POLICY[key]]
    call.answer["PolicyARN"] = f"arn:aws:autoscaling:{call.region}:{ACCOUNT}:scalingPolicy:{NUMBERS.setdefault(key, str(uuid.uuid4()))}:autoScalingGroupName/{name}:policyName/{p['PolicyName']}"
    call.answer["Alarms"] = alarms


NUMBERS = {}


@after("autoscaling", "DescribePolicies")
def policies(call):
    for p in call.answer["ScalingPolicies"]:
        key = p["AutoScalingGroupName"], p["PolicyName"]
        p["Enabled"] = True
        for k in ("PredictiveScalingConfiguration",):
            if not p.get(k):
                p.pop(k, None)
        if key in NUMBERS:
            p["PolicyARN"] = re.sub(r"scalingPolicy:[0-9a-f-]+", "scalingPolicy:" + NUMBERS[key], p["PolicyARN"])
        if key in POLICY:
            p["Alarms"] = [{"AlarmName": a, "AlarmARN": f"arn:aws:cloudwatch:{call.region}:{ACCOUNT}:alarm:{a}"} for a in POLICY[key]]


REFRESH = {}


@instead("autoscaling", "StartInstanceRefresh")
def refresh(call):
    """Replaces every server by one of the wanted version. AWS does it one after the other, here it happens at once."""
    name, wanted = call.params["AutoScalingGroupName"], (call.params.get("DesiredConfiguration") or {}).get("LaunchTemplate") or {}
    g = call.state().autoscaling_groups[name]
    if wanted.get("Version"):
        g.launch_template_version = wanted["Version"]
    old, number = list(g.instance_states), str(uuid.uuid4())
    g.instance_states = []
    g.replace_autoscaling_group_instances(len(old), g.get_propagated_tags())
    call.state().ec2_backend.terminate_instances([s.instance.id for s in old]) if old else None
    note_new(call, g, f"At {when()} an instance was launched in response to an instance refresh.")
    REFRESH.setdefault(name, []).insert(0, {"InstanceRefreshId": number, "AutoScalingGroupName": name, "Status": "Successful", "StartTime": now(), "EndTime": now(),
                                            "PercentageComplete": 100, "InstancesToUpdate": 0})
    return {"InstanceRefreshId": number}


@instead("autoscaling", "DescribeInstanceRefreshes")
def refreshes(call):
    return {"InstanceRefreshes": REFRESH.get(call.params["AutoScalingGroupName"], [])}


# -- load balancers
@before("elbv2", "CreateLoadBalancer")
def way_out(call):
    p, ec2 = call.params, backend("ec2", call.region)
    subnets = [ec2.subnets[z][s] for s in p.get("Subnets") or [] for z in ec2.subnets if s in ec2.subnets[z]]
    if subnets and p.get("Scheme", "internet-facing") == "internet-facing":
        vpc = subnets[0].vpc_id
        if not any(g.vpc and g.vpc.id == vpc for g in ec2.internet_gateways.values()):
            raise Refuse("InvalidSubnet", f"VPC {vpc} has no internet gateway", 400)


@before("elbv2", "CreateListener", "ModifyListener")
def certificate_is_ready(call):
    for c in call.params.get("Certificates") or []:
        arn = c.get("CertificateArn", "")
        if ":acm:" not in arn:
            continue
        cert = backend("acm", call.region)._certificates.get(arn)
        if cert is None:
            raise Refuse("CertificateNotFound", f"Certificate '{arn}' not found", 400)
        if cert.type != "IMPORTED" and cert.status != "ISSUED":
            raise Refuse("UnsupportedCertificate", f"The certificate '{arn}' must have a fully-qualified domain name, a supported signature, and a supported key size.", 400)


@after("elbv2", "DescribeTargetGroups")
def one_balancer_once(call):
    for t in call.answer["TargetGroups"]:
        t["LoadBalancerArns"] = list(dict.fromkeys(t.get("LoadBalancerArns") or []))


TARGET_DEFAULTS = {
    "target_group_health.unhealthy_state_routing.minimum_healthy_targets.percentage": "off", "target_group_health.unhealthy_state_routing.minimum_healthy_targets.count": "1",
    "target_group_health.dns_failover.minimum_healthy_targets.percentage": "off", "target_group_health.dns_failover.minimum_healthy_targets.count": "1",
    "deregistration_delay.timeout_seconds": "300", "stickiness.enabled": "false", "stickiness.type": "lb_cookie", "stickiness.lb_cookie.duration_seconds": "86400",
    "stickiness.app_cookie.duration_seconds": "86400", "stickiness.app_cookie.cookie_name": "", "slow_start.duration_seconds": "0", "load_balancing.algorithm.type": "round_robin",
    "load_balancing.algorithm.anomaly_mitigation": "off", "load_balancing.cross_zone.enabled": "use_load_balancer_configuration"}
BALANCER_DEFAULTS = {
    "access_logs.s3.enabled": "false", "access_logs.s3.bucket": "", "access_logs.s3.prefix": "", "health_check_logs.s3.enabled": "false", "health_check_logs.s3.bucket": "",
    "health_check_logs.s3.prefix": "", "connection_logs.s3.enabled": "false", "connection_logs.s3.bucket": "", "connection_logs.s3.prefix": "", "idle_timeout.timeout_seconds": "60",
    "deletion_protection.enabled": "false", "routing.http2.enabled": "true", "routing.http.drop_invalid_header_fields.enabled": "false", "routing.http.xff_client_port.enabled": "false",
    "routing.http.preserve_host_header.enabled": "false", "routing.http.xff_header_processing.mode": "append", "load_balancing.cross_zone.enabled": "true",
    "routing.http.desync_mitigation_mode": "defensive", "client_keep_alive.seconds": "3600", "waf.fail_open.enabled": "false",
    "routing.http.x_amzn_tls_version_and_cipher_suite.enabled": "false", "routing.http.x_amzn_tls_kx.enabled": "false", "zonal_shift.config.enabled": "false"}
ANSWER_HEADERS = ("strict_transport_security", "access_control_allow_origin", "access_control_allow_methods", "access_control_allow_headers", "access_control_allow_credentials",
                  "access_control_expose_headers", "access_control_max_age", "content_security_policy", "x_content_type_options", "x_frame_options")
CLIENT_HEADERS = ("x_amzn_mtls_clientcert_serial_number", "x_amzn_mtls_clientcert_issuer", "x_amzn_mtls_clientcert_subject", "x_amzn_mtls_clientcert_validity",
                  "x_amzn_mtls_clientcert_leaf", "x_amzn_mtls_clientcert", "x_amzn_tls_version", "x_amzn_tls_cipher_suite")
ZONES = {"us-east-1": "Z35SXDOTRQ7X7K", "us-east-2": "Z3AADJGX6KTTL2", "us-west-1": "Z368ELLRRE2KJ0", "us-west-2": "Z1H1FL5HABSF5",
         "eu-west-1": "Z32O12XQLNTSW2", "eu-central-1": "Z215JYRZR1TBD5"}  # the DNS zones of AWS, from its documentation


def fill(call, defaults, network=False):
    have = {x["Key"]: x["Value"] for x in call.answer["Attributes"]}
    call.answer["Attributes"] = [{"Key": k, "Value": have.get(k, v)} for k, v in defaults.items()]


def http(call):
    tg = call.state().target_groups.get(call.params.get("TargetGroupArn"))
    return tg is not None and tg.protocol in ("HTTP", "HTTPS")


@after("elbv2", "DescribeTargetGroupAttributes", "ModifyTargetGroupAttributes")
def target_attributes(call):
    if http(call):
        fill(call, TARGET_DEFAULTS)


@after("elbv2", "DescribeLoadBalancerAttributes", "ModifyLoadBalancerAttributes")
def balancer_attributes(call):
    b = call.state().load_balancers.get(call.params["LoadBalancerArn"])
    if b is not None and "loadbalancer/app/" in b.arn:
        KEPT.setdefault(b.arn, {}).update({a["Key"]: a.get("Value", "") for a in call.params.get("Attributes") or []})
        fill(call, {**BALANCER_DEFAULTS, **KEPT[b.arn]})
        call.answer["Attributes"] = [{**a, "Value": KEPT[b.arn].get(a["Key"], a["Value"] if a["Key"] in KEPT[b.arn] else BALANCER_DEFAULTS.get(a["Key"], a["Value"]))}
                                     for a in call.answer["Attributes"]]


KEPT = {}


@after("elbv2", "DescribeListenerAttributes", "ModifyListenerAttributes")
def listener_attributes(call):
    arn = call.params["ListenerArn"]
    if "listener/app/" not in arn:
        return
    KEPT.setdefault(arn, {}).update({a["Key"]: a.get("Value", "") for a in call.params.get("Attributes") or []})
    all_ = {f"routing.http.response.{h}.header_value": "" for h in ANSWER_HEADERS}
    all_["routing.http.response.server.enabled"] = "true"
    secure = any(l.protocol == "HTTPS" for b in call.state().load_balancers.values() for l in b.listeners.values() if l.arn == arn)
    if secure:
        all_.update({f"routing.http.request.{h}.header_name": "" for h in CLIENT_HEADERS})
    call.answer["Attributes"] = [{"Key": k, "Value": v} for k, v in {**all_, **KEPT[arn]}.items()]


@after("elbv2", "CreateLoadBalancer", "DescribeLoadBalancers")
def balancers(call):
    for b in call.answer["LoadBalancers"]:
        real = call.state().load_balancers[b["LoadBalancerArn"]]
        if real.dns_name.startswith(real.name + "-1."):
            real.dns_name = real.dns_name.replace("-1.", f"-{random.randrange(10**8, 10**9)}.", 1)
        b.update(DNSName=real.dns_name, CanonicalHostedZoneId=ZONES.get(call.region, b["CanonicalHostedZoneId"]), Scheme=b.get("Scheme") or "internet-facing")
        for z in b["AvailabilityZones"]:
            z.setdefault("LoadBalancerAddresses", [])
        if call.operation == "DescribeLoadBalancers":
            b["EnablePrefixForIpv6SourceNat"] = "off"
        else:
            b["State"] = {"Code": "provisioning"}


@before("elbv2", "DescribeLoadBalancers")
def names_exist(call):
    names, arns = call.params.get("Names") or [], call.params.get("LoadBalancerArns") or []
    have = call.state().load_balancers
    if any(n not in {b.name for b in have.values()} for n in names):
        raise Refuse("LoadBalancerNotFound", f"Load balancers '[{', '.join(names)}]' not found", 400)
    if any(a not in have for a in arns):
        raise Refuse("LoadBalancerNotFound", "One or more load balancers not found", 400)


@after("elbv2", "CreateListener", "DescribeListeners", "ModifyListener")
def listeners(call):
    for l in call.answer["Listeners"]:
        if not l.get("AlpnPolicy"):
            l.pop("AlpnPolicy", None)
        if l["Protocol"] not in ("HTTPS", "TLS"):
            l.pop("SslPolicy", None)
        elif call.operation == "DescribeListeners":
            l.setdefault("MutualAuthentication", {"Mode": "off"})
        for a in l["DefaultActions"]:
            if a["Type"] == "forward" and a.get("TargetGroupArn"):
                a.setdefault("ForwardConfig", {"TargetGroups": [{"TargetGroupArn": a["TargetGroupArn"], "Weight": 1}], "TargetGroupStickinessConfig": {"Enabled": False}})


@after("elbv2", "DescribeCapacityReservation")
def nothing_reserved(call):
    call.answer["DecreaseRequestsRemaining"] = 2
    if not call.answer.get("MinimumLoadBalancerCapacity"):
        call.answer["CapacityReservationState"] = []


@after("elbv2", "DescribeTargetHealth")
def health(call):
    elb = call.state()
    tg = elb.target_groups[call.params["TargetGroupArn"]]
    used = any(call.params["TargetGroupArn"] in json.dumps([a.to_dict() if hasattr(a, "to_dict") else getattr(a, "data", {}) for a in l.default_actions], default=str)
               for b in elb.load_balancers.values() for l in b.listeners.values())
    ended = {i.id for i in backend("ec2", call.region).all_instances() if i._state.name == "terminated"}
    call.answer["TargetHealthDescriptions"] = [t for t in call.answer["TargetHealthDescriptions"] if t["Target"]["Id"] not in ended]
    for t in call.answer["TargetHealthDescriptions"]:
        if t.get("HealthCheckPort") == "traffic-port":
            t["HealthCheckPort"] = str(t["Target"].get("Port") or tg.port)
        if not used and t["TargetHealth"]["State"] == "healthy":
            t["TargetHealth"] = {"State": "unused", "Reason": "Target.NotInUse", "Description": "Target group is not configured to receive traffic from the load balancer"}
