"""ECS, certificates and automatic scaling"""
import random, string, uuid
from datetime import datetime, timezone

from layer import ACCOUNT, Refuse, after, backend, before, instead, now
from people import ME, role

MADE = {}


@after("ecs", "CreateCluster", "DescribeClusters", "DeleteCluster")
def clusters(call):
    for c in call.answer.get("clusters") or [call.answer["cluster"]]:
        c.setdefault("statistics", [])
        c.setdefault("capacityProviders", [])
        c.setdefault("defaultCapacityProviderStrategy", [])
        if call.operation == "DeleteCluster":
            c["tags"] = []


@before("ecs", "RegisterTaskDefinition")
def roles_exist(call):
    for k in ("taskRoleArn", "executionRoleArn"):
        arn = call.params.get(k)
        if arn and arn.startswith(f"arn:aws:iam::{ACCOUNT}:") and role(arn) is None:
            raise Refuse("ClientException", "Role is not valid")


def abilities(t):
    """What a computer must be able to do to run this. AWS derives it from the definition."""
    c, out = t.get("containerDefinitions", []), {"com.amazonaws.ecs.capability.docker-remote-api.1.18", "ecs.capability.task-eni"} if t.get("networkMode") == "awsvpc" else set()
    if any(".dkr.ecr." in x.get("image", "") for x in c):
        out |= {"com.amazonaws.ecs.capability.ecr-auth", "ecs.capability.execution-role-ecr-pull", "com.amazonaws.ecs.capability.docker-remote-api.1.19"}
    if any(x.get("logConfiguration", {}).get("logDriver") == "awslogs" for x in c):
        out |= {"com.amazonaws.ecs.capability.logging-driver.awslogs", "com.amazonaws.ecs.capability.docker-remote-api.1.19"}
        if t.get("executionRoleArn"):
            out.add("ecs.capability.execution-role-awslogs")
    if t.get("taskRoleArn"):
        out.add("com.amazonaws.ecs.capability.task-iam-role")
    if any(x.get("stopTimeout") or x.get("dependsOn") for x in c):
        out.add("ecs.capability.container-ordering")
    return [{"name": n} for n in sorted(out)]


@after("ecs", "RegisterTaskDefinition", "DescribeTaskDefinition", "DeregisterTaskDefinition")
def definitions(call):
    t = call.answer["taskDefinition"]
    arn = t["taskDefinitionArn"]
    t["registeredAt"], t["registeredBy"] = MADE.setdefault(arn, now()), ME
    if "FARGATE" in t.get("compatibilities", []) and "MANAGED_INSTANCES" not in t["compatibilities"]:
        t["compatibilities"].append("MANAGED_INSTANCES")
    for c in t["containerDefinitions"]:
        c.setdefault("systemControls", [])
        for p in c.get("portMappings", []):
            if t.get("networkMode") == "awsvpc" or p.get("hostPort"):
                p.setdefault("hostPort", p["containerPort"])
                if t.get("networkMode") == "awsvpc":
                    p["hostPort"] = p["containerPort"]
    t["requiresAttributes"] = abilities(t)
    if call.operation == "RegisterTaskDefinition" and call.params.get("tags"):
        call.answer["tags"] = TAGS[arn] = call.params["tags"]
    if call.operation == "DescribeTaskDefinition":
        call.answer["tags"] = TAGS.get(arn, []) if "TAGS" in (call.params.get("include") or []) and t["status"] == "ACTIVE" else []


TAGS, ASKED, NUMBERS = {}, {}, {}
BREAKER = {"resetOnHealthyTask": True, "thresholdConfiguration": {"type": "BOUNDED_PERCENT", "value": 50}}


@after("ecs", "CreateService", "UpdateService", "DescribeServices", "DeleteService")
def services(call):
    for s in call.answer.get("services") or ([call.answer["service"]] if "service" in call.answer else []):
        arn = s["serviceArn"]
        if call.operation in ("CreateService", "UpdateService"):
            ASKED[arn] = {**ASKED.get(arn, {}), **{k: v for k, v in call.params.items() if v is not None}}
        asked, made = ASKED.get(arn, {}), MADE.setdefault(arn, now())
        gone = call.operation == "DeleteService"
        young = (now() - made).total_seconds() < 30  # the first containers come later
        wanted = dict(asked.get("deploymentConfiguration") or {})
        breaker = dict(wanted.get("deploymentCircuitBreaker") or {"enable": False, "rollback": False})
        if breaker.get("enable") and not gone:
            breaker = {**breaker, **BREAKER}
        conf = {"deploymentCircuitBreaker": breaker, "maximumPercent": wanted.get("maximumPercent", 200), "minimumHealthyPercent": wanted.get("minimumHealthyPercent", 100),
                "strategy": wanted.get("strategy", "ROLLING")}
        if not gone:
            conf["bakeTimeInMinutes"] = 0
        fargate = s.get("launchType") == "FARGATE"
        s.update(createdAt=made, createdBy=ME, deploymentConfiguration=conf, availabilityZoneRebalancing=asked.get("availabilityZoneRebalancing", "ENABLED"),
                 enableECSManagedTags=bool(asked.get("enableECSManagedTags")), enableExecuteCommand=bool(asked.get("enableExecuteCommand")),
                 healthCheckGracePeriodSeconds=int(asked.get("healthCheckGracePeriodSeconds") or 0), resourceManagementType="CUSTOMER", placementStrategy=[], placementConstraints=[],
                 roleArn=f"arn:aws:iam::{ACCOUNT}:role/aws-service-role/ecs.amazonaws.com/AWSServiceRoleForECS")
        s.setdefault("serviceRegistries", [])
        s.setdefault("events", [])
        if not s.get("taskSets"):
            s.pop("taskSets", None)
        if fargate:
            s.update(platformFamily="Linux", platformVersion=s.get("platformVersion") or "LATEST")
        if young or gone:
            s["runningCount"] = s["pendingCount"] = 0
        if gone:
            s.update(status="DRAINING", desiredCount=0)
        if call.operation != "DescribeServices" or "TAGS" not in (call.params.get("include") or []):
            if call.operation != "CreateService":
                s.pop("tags", None)
        revisions = []
        for d in s.get("deployments", []):
            number = d["id"].split("/")[-1]
            d["createdAt"] = made if d.get("status") == "PRIMARY" and len(s["deployments"]) == 1 else d.get("createdAt", made)
            d["updatedAt"] = now() if gone or call.operation == "UpdateService" else d["createdAt"]
            d["networkConfiguration"] = s.get("networkConfiguration") or d.get("networkConfiguration")
            settled = s["desiredCount"] == 0 and not gone and call.operation == "DescribeServices" or d.get("rolloutState") == "COMPLETED" and not young
            d.update(rolloutState="COMPLETED" if settled else "IN_PROGRESS", failedTasks=0)
            d["rolloutStateReason"] = f"ECS deployment {d['id']} {'in progress' if d['rolloutState'] == 'IN_PROGRESS' else 'completed'}."
            if fargate:
                d.update(platformFamily="Linux", platformVersion="1.4.0", launchType="FARGATE")
            if young or gone or s["desiredCount"] == 0:
                d.update(desiredCount=0, pendingCount=0, runningCount=0)
            name = arn.split(":service/")[-1]
            revisions.append({"arn": f"arn:aws:ecs:{call.region}:{ACCOUNT}:service-revision/{name}/{number}", "requestedTaskCount": d["desiredCount"],
                              "runningTaskCount": d["runningCount"], "pendingTaskCount": d["pendingCount"]})
        if not gone:
            s["currentServiceRevisions"] = revisions
        if call.operation == "DescribeServices" and s["status"] == "ACTIVE" and (now() - made).total_seconds() >= 7:  # the first deployment gets its number later
            s["currentServiceDeployment"] = f"arn:aws:ecs:{call.region}:{ACCOUNT}:service-deployment/{arn.split(':service/')[-1]}/" + NUMBERS.setdefault(arn, "".join(random.choices(string.ascii_letters + string.digits + "_-", k=21)))


# -- automatic scaling of services
TARGETS = {}


def target(call, p):
    key = p["ServiceNamespace"], p["ResourceId"], p["ScalableDimension"]
    return TARGETS.setdefault(key, {"arn": f"arn:aws:application-autoscaling:{call.region}:{ACCOUNT}:scalable-target/0ec5{uuid.uuid4().hex}", "tags": {}})


@after("application-autoscaling", "RegisterScalableTarget")
def registered(call):
    t = target(call, call.params)
    t["tags"].update(call.params.get("Tags") or {})
    call.answer["ScalableTargetARN"] = t["arn"]


@after("application-autoscaling", "DescribeScalableTargets")
def targets(call):
    for x in call.answer["ScalableTargets"]:
        x["ScalableTargetARN"] = target(call, x)["arn"]
        if x["ServiceNamespace"] == "ecs":
            x["RoleARN"] = f"arn:aws:iam::{ACCOUNT}:role/aws-service-role/ecs.application-autoscaling.amazonaws.com/AWSServiceRoleForApplicationAutoScaling_ECSService"
        s = x.get("SuspendedState") or {}
        x["SuspendedState"] = {k: bool(s.get(k)) for k in ("DynamicScalingInSuspended", "DynamicScalingOutSuspended", "ScheduledScalingSuspended")}


def by_arn(call):
    t = next((t for t in TARGETS.values() if t["arn"] == call.params["ResourceARN"]), None)
    if t is None:
        raise Refuse("ResourceNotFoundException", f"No scalable target found for resource ARN: {call.params['ResourceARN']}")
    return t


@instead("application-autoscaling", "ListTagsForResource")
def tags(call):
    return {"Tags": by_arn(call)["tags"]}


@instead("application-autoscaling", "TagResource")
def tag(call):
    by_arn(call)["tags"].update(call.params["Tags"])
    return {}


@instead("application-autoscaling", "UntagResource")
def untag(call):
    for k in call.params["TagKeys"]:
        by_arn(call)["tags"].pop(k, None)
    return {}


# -- certificates
USES = {"1.3.6.1.5.5.7.3.1": "TLS_WEB_SERVER_AUTHENTICATION", "1.3.6.1.5.5.7.3.2": "TLS_WEB_CLIENT_AUTHENTICATION"}


def load(call, arn):
    from cryptography import x509
    text = getattr(backend("acm", call.region)._certificates.get(arn), "cert", None)
    return x509.load_pem_x509_certificate(text if isinstance(text, bytes) else text.encode()) if text else None


def names(x):
    from cryptography import x509
    try:
        return x.extensions.get_extension_for_class(x509.SubjectAlternativeName).value.get_values_for_type(x509.DNSName)
    except x509.ExtensionNotFound:
        return []


def usages(x):
    from cryptography import x509
    try:
        return [{"Name": USES.get(u.dotted_string, "CUSTOM"), "OID": u.dotted_string} for u in x.extensions.get_extension_for_class(x509.ExtendedKeyUsage).value]
    except x509.ExtensionNotFound:
        return []


@after("acm", "DescribeCertificate")
def certificate(call):
    c = call.answer["Certificate"]
    if c.get("Type") == "IMPORTED":
        cn = c.get("DomainName")
        x = load(call, c["CertificateArn"])
        if x is not None:
            number = f"{x.serial_number:032x}"
            c.update(CreatedAt=c.get("CreatedAt") or c["ImportedAt"], Serial=":".join(number[i:i + 2] for i in range(0, len(number), 2)), SubjectAlternativeNames=names(x) or [cn],
                     ExtendedKeyUsages=usages(x))
        c.update(Issuer=cn if c.get("Issuer") in (None, "", f"CN={cn}") else c["Issuer"].removeprefix("CN="), DomainValidationOptions=[{"DomainName": cn}],
                 KeyUsages=c.get("KeyUsages") or [{"Name": "ANY"}], RenewalEligibility="INELIGIBLE", CertificateKeyPairOrigin="CUSTOMER_PROVIDED",
                 Options={"CertificateTransparencyLoggingPreference": "DISABLED", "Export": "DISABLED"}, KeyAlgorithm=(c.get("KeyAlgorithm") or "RSA-2048").replace("_", "-"))


@before("ecs", "CreateService", "UpdateService")
def port_exists(call):
    """The load balancer can only send to a port that the container has."""
    p, name = call.params, call.params.get("taskDefinition")
    if not name or not p.get("loadBalancers"):
        return
    try:
        containers = call.state().describe_task_definition(name).container_definitions
    except Exception:
        return  # moto refuses it
    for l in p["loadBalancers"]:
        c = next((c for c in containers if c["name"] == l.get("containerName")), None)
        if c is None:
            raise Refuse("InvalidParameterException", f"The container {l.get('containerName')} does not exist in the task definition.")
        if l.get("containerPort") not in [m.get("containerPort") for m in c.get("portMappings", [])]:
            raise Refuse("InvalidParameterException", f"The container {c['name']} did not have a container port {l.get('containerPort')} defined.")
