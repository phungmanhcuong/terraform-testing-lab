"""Lists or deletes what a recording of network-services/ left in AWS, before clean.py removes the rest.
Only things whose name, or tag "run", starts with tftest-<run> are touched.

    python clean_network.py list|delete <run, 8 characters>
"""
import re, sys, time
from concurrent.futures import ThreadPoolExecutor

import boto3
from botocore.config import Config
from botocore.exceptions import ClientError

mode, run = sys.argv[1], sys.argv[2]
assert mode in ("list", "delete") and re.fullmatch(r"[0-9a-f]{8}", run), __doc__
P, HOME, WEST = f"tftest-{run}", "us-east-1", "us-west-2"
conf = Config(retries={"max_attempts": 8, "mode": "adaptive"})
c = lambda service, region=HOME: boto3.client(service, region_name=region, config=conf)


def pages(client, method, key, **kw):
    if client.can_paginate(method):
        return [x for p in client.get_paginator(method).paginate(**kw) for x in p.get(key, [])]
    return getattr(client, method)(**kw).get(key, [])


def quiet(f, *a, **k):
    try:
        return f(*a, **k)
    except ClientError as e:
        if not re.search(r"NotFound|NoSuch|does not exist|not found", str(e)):
            print("    ", re.sub(r"\d{12}", "<account>", str(e))[:220])


def tag(x):
    for t in x.get("Tags") or x.get("TagSet") or x.get("tags") or []:
        if t.get("Key", t.get("key")) == "run":
            return str(t.get("Value", t.get("value"))).startswith(P)
    return False


ARNS = {}


def by_tag(kind, region=HOME):  # everything with our tag, asked once in each round
    if region not in ARNS:
        ARNS[region] = [x["ResourceARN"] for x in pages(c("resourcegroupstaggingapi", region), "get_resources", "ResourceTagMappingList", TagFilters=[{"Key": "run"}]) if any(t["Key"] == "run" and t["Value"].startswith(P) for t in x["Tags"])]
    return [a for a in ARNS[region] if re.search(kind, a)]


def ec2(method, key, id_, dead=("deleted", "deleting"), **kw):
    def look():
        return [x[id_] for x in pages(c("ec2"), method, key, **kw) if tag(x) and str(x.get("State", x.get("Status", ""))).lower() not in dead and (x.get("Status") or {}) != {"Code": "deleted"} and not (isinstance(x.get("Status"), dict) and x["Status"].get("Code") in dead)]
    return look


def firewall(arn):
    n = c("network-firewall")
    for f, k in ((n.update_firewall_delete_protection, "DeleteProtection"), (n.update_subnet_change_protection, "SubnetChangeProtection"), (n.update_firewall_policy_change_protection, "FirewallPolicyChangeProtection")):
        quiet(f, FirewallArn=arn, **{k: False})
    now = n.describe_logging_configuration(FirewallArn=arn).get("LoggingConfiguration", {}).get("LogDestinationConfigs", [])
    while now:
        now = now[:-1]
        quiet(n.update_logging_configuration, FirewallArn=arn, LoggingConfiguration={"LogDestinationConfigs": now})
    n.delete_firewall(FirewallArn=arn)


def zone(id_):
    r = c("route53")
    for v in r.list_hosted_zones()["HostedZones"]:
        if v["Id"] == id_:
            old = [x for x in r.list_resource_record_sets(HostedZoneId=id_)["ResourceRecordSets"] if x["Type"] not in ("NS", "SOA")]
            old and r.change_resource_record_sets(HostedZoneId=id_, ChangeBatch={"Changes": [{"Action": "DELETE", "ResourceRecordSet": x} for x in old]})
            r.delete_hosted_zone(Id=id_)


def zones():
    r = c("route53")
    ids = [z["Id"] for z in r.list_hosted_zones()["HostedZones"] if "ServicePrincipal" not in z.get("LinkedService", {})]
    return [i for i in ids if any(t["Key"] == "run" and t["Value"].startswith(P) for t in r.list_tags_for_resource(ResourceType="hostedzone", ResourceId=i.split("/")[-1])["ResourceTagSet"]["Tags"])]


def namespace(id_):
    s = c("servicediscovery")
    for v in s.list_services(Filters=[{"Name": "NAMESPACE_ID", "Values": [id_]}])["Services"]:
        for i in s.list_instances(ServiceId=v["Id"])["Instances"]:
            quiet(s.deregister_instance, ServiceId=v["Id"], InstanceId=i["Id"])
        time.sleep(15)
        quiet(s.delete_service, Id=v["Id"])
    s.delete_namespace(Id=id_)


def accelerator(arn):
    g = c("globalaccelerator", WEST)
    for x in g.list_listeners(AcceleratorArn=arn)["Listeners"]:
        for e in g.list_endpoint_groups(ListenerArn=x["ListenerArn"])["EndpointGroups"]:
            quiet(g.delete_endpoint_group, EndpointGroupArn=e["EndpointGroupArn"])
        quiet(g.delete_listener, ListenerArn=x["ListenerArn"])
    g.update_accelerator(AcceleratorArn=arn, Enabled=False)
    for _ in range(40):
        if g.describe_accelerator(AcceleratorArn=arn)["Accelerator"]["Status"] == "DEPLOYED":
            break
        time.sleep(10)
    g.delete_accelerator(AcceleratorArn=arn)


def lattice(kind):
    v = c("vpc-lattice")
    if kind == "links":
        out = []
        for n in pages(v, "list_service_networks", "items"):
            if n["name"].startswith(P):
                out += [("s", x["id"]) for x in pages(v, "list_service_network_service_associations", "items", serviceNetworkIdentifier=n["id"])]
                out += [("v", x["id"]) for x in pages(v, "list_service_network_vpc_associations", "items", serviceNetworkIdentifier=n["id"])]
        return [f"{a}:{b}" for a, b in out]
    return [x["id"] for x in pages(v, {"service": "list_services", "network": "list_service_networks", "targets": "list_target_groups"}[kind], "items") if x["name"].startswith(P)]


def lattice_link(x):
    kind, id_ = x.split(":", 1)
    v = c("vpc-lattice")
    v.delete_service_network_service_association(serviceNetworkServiceAssociationIdentifier=id_) if kind == "s" else v.delete_service_network_vpc_association(serviceNetworkVpcAssociationIdentifier=id_)


def wafs(method, key):
    return lambda: [f"{x['Name']}|{x['Id']}" for x in getattr(c("wafv2"), method)(Scope="REGIONAL")[key] if x["Name"].startswith(P)]


def waf_gone(get, delete, key):
    def gone(x):
        name, id_ = x.split("|")
        w, a = c("wafv2"), dict(Name=x.split("|")[0], Scope="REGIONAL", Id=id_)
        if key == "WebACL":
            arn = w.get_web_acl(**a)["WebACL"]["ARN"]
            for r in w.list_resources_for_web_acl(WebACLArn=arn)["ResourceArns"]:
                quiet(w.disassociate_web_acl, ResourceArn=r)
        getattr(w, delete)(**a, LockToken=getattr(w, get)(**a)["LockToken"])
    return gone


def detectors():
    g = c("guardduty", WEST)
    return [d for d in g.list_detectors()["DetectorIds"] if g.get_detector(DetectorId=d).get("Tags", {}).get("run", "").startswith(P)]


def ipam_gone(id_):
    c("ec2").delete_ipam(IpamId=id_, Cascade=True)


def dns(method, key, delete, param, **kw):
    s = lambda: c("route53resolver")
    return (lambda: [x["Id"] for x in pages(s(), method, key) if str(x.get("Name", "")).startswith(P)], lambda i: getattr(s(), delete)(**{param: i}))


def dns_group_links():
    r = c("route53resolver")
    return [x["Id"] for x in pages(r, "list_firewall_rule_group_associations", "FirewallRuleGroupAssociations") if x["Name"].startswith(P)]


def dns_group(id_):
    r = c("route53resolver")
    for x in r.list_firewall_rules(FirewallRuleGroupId=id_)["FirewallRules"]:
        quiet(r.delete_firewall_rule, FirewallRuleGroupId=id_, FirewallDomainListId=x["FirewallDomainListId"])
    r.delete_firewall_rule_group(FirewallRuleGroupId=id_)


def resolver_rule(id_):
    r = c("route53resolver")
    for a in r.list_resolver_rule_associations(Filters=[{"Name": "ResolverRuleId", "Values": [id_]}])["ResolverRuleAssociations"]:
        quiet(r.disassociate_resolver_rule, VPCId=a["VPCId"], ResolverRuleId=id_)
    r.delete_resolver_rule(ResolverRuleId=id_)


def query_log(id_):
    r = c("route53resolver")
    for a in r.list_resolver_query_log_config_associations(Filters=[{"Name": "ResolverQueryLogConfigId", "Values": [id_]}])["ResolverQueryLogConfigAssociations"]:
        quiet(r.disassociate_resolver_query_log_config, ResolverQueryLogConfigId=id_, ResourceId=a["ResourceId"])
    r.delete_resolver_query_log_config(ResolverQueryLogConfigId=id_)


def pool_gone(id_):
    i = c("cognito-idp")
    d = i.describe_user_pool(UserPoolId=id_)["UserPool"].get("Domain")
    d and quiet(i.delete_user_pool_domain, Domain=d, UserPoolId=id_)
    i.delete_user_pool(UserPoolId=id_)


def vpn_gateway(id_):
    e = c("ec2")
    for a in e.describe_vpn_gateways(VpnGatewayIds=[id_])["VpnGateways"][0]["VpcAttachments"]:
        a["State"] == "attached" and quiet(e.detach_vpn_gateway, VpnGatewayId=id_, VpcId=a["VpcId"])
    e.delete_vpn_gateway(VpnGatewayId=id_)


def network_parts(vpc):  # what clean.py does not know
    e, f = c("ec2"), [{"Name": "vpc-id", "Values": [vpc]}]
    for a in e.describe_network_acls(Filters=f)["NetworkAcls"]:
        a["IsDefault"] or a["Associations"] or quiet(e.delete_network_acl, NetworkAclId=a["NetworkAclId"])
    for t in e.describe_route_tables(Filters=f)["RouteTables"]:
        for a in t["Associations"]:
            a["Main"] or quiet(e.disassociate_route_table, AssociationId=a["RouteTableAssociationId"])
    e.associate_dhcp_options(DhcpOptionsId="default", VpcId=vpc)


def lattice_more(kind):
    v = c("vpc-lattice")
    method = {"gateway": "list_resource_gateways", "config": "list_resource_configurations", "proof": "list_domain_verifications"}[kind]
    out = pages(v, method, "items")
    if kind == "proof":
        return [x["id"] for x in out if v.list_tags_for_resource(resourceArn=x["arn"])["tags"].get("run", "").startswith(P)]
    return [x["id"] for x in out if x["name"].startswith(P)]


def lattice_resources():
    v = c("vpc-lattice")
    return [y["id"] for n in pages(v, "list_service_networks", "items") if n["name"].startswith(P) for y in pages(v, "list_service_network_resource_associations", "items", serviceNetworkIdentifier=n["id"])]


def service_gone(id_):
    v = c("vpc-lattice")
    for g in pages(v, "list_target_groups", "items"):
        if g["name"].startswith(P):
            old = pages(v, "list_targets", "items", targetGroupIdentifier=g["id"])
            old and quiet(v.deregister_targets, targetGroupIdentifier=g["id"], targets=[{k: t[k] for k in ("id", "port") if k in t} for t in old])
    v.delete_service(serviceIdentifier=id_)


def pages_of_connections(id_):
    e = c("ec2")
    left = [x["VpcEndpointId"] for x in e.describe_vpc_endpoint_connections(Filters=[{"Name": "service-id", "Values": [id_]}])["VpcEndpointConnections"] if x["VpcEndpointState"] in ("available", "pendingAcceptance")]
    left and quiet(e.reject_vpc_endpoint_connections, ServiceId=id_, VpcEndpointIds=left)
    e.delete_vpc_endpoint_service_configurations(ServiceIds=[id_])


nf = lambda: c("network-firewall")
named = lambda service, method, key, field, **kw: (lambda: [x[field] for x in pages(c(service), method, key, **kw) if x.get("Name", x.get("name", "")).startswith(P)])
E = lambda f, k: (lambda i: getattr(c("ec2"), f)(**{k: i}))
KINDS = [
    (1, "server", lambda: [i["InstanceId"] for r in pages(c("ec2"), "describe_instances", "Reservations", Filters=[{"Name": "instance-state-name", "Values": ["pending", "running", "stopping", "stopped"]}]) for i in r["Instances"] if tag(i)], lambda i: c("ec2").terminate_instances(InstanceIds=[i])),
    (1, "firewall endpoint", lambda: [x["VpcEndpointAssociationArn"] for x in pages(nf(), "list_vpc_endpoint_associations", "VpcEndpointAssociations") if any(t["Key"] == "run" and t["Value"].startswith(P) for t in nf().list_tags_for_resource(ResourceArn=x["VpcEndpointAssociationArn"])["Tags"])], lambda a: nf().delete_vpc_endpoint_association(VpcEndpointAssociationArn=a)),
    (1, "transit connect peer", ec2("describe_transit_gateway_connect_peers", "TransitGatewayConnectPeers", "TransitGatewayConnectPeerId"), E("delete_transit_gateway_connect_peer", "TransitGatewayConnectPeerId")),
    (1, "transit connect", ec2("describe_transit_gateway_connects", "TransitGatewayConnects", "TransitGatewayAttachmentId"), E("delete_transit_gateway_connect", "TransitGatewayAttachmentId")),
    (1, "transit peering", ec2("describe_transit_gateway_peering_attachments", "TransitGatewayPeeringAttachments", "TransitGatewayAttachmentId"), E("delete_transit_gateway_peering_attachment", "TransitGatewayAttachmentId")),
    (1, "multicast domain", ec2("describe_transit_gateway_multicast_domains", "TransitGatewayMulticastDomains", "TransitGatewayMulticastDomainId"), E("delete_transit_gateway_multicast_domain", "TransitGatewayMulticastDomainId")),
    (1, "policy table", ec2("describe_transit_gateway_policy_tables", "TransitGatewayPolicyTables", "TransitGatewayPolicyTableId"), E("delete_transit_gateway_policy_table", "TransitGatewayPolicyTableId")),
    (1, "connect endpoint", ec2("describe_instance_connect_endpoints", "InstanceConnectEndpoints", "InstanceConnectEndpointId", dead=("delete-in-progress", "delete-complete")), E("delete_instance_connect_endpoint", "InstanceConnectEndpointId")),
    (1, "lattice resource link", lattice_resources, lambda i: c("vpc-lattice").delete_service_network_resource_association(serviceNetworkResourceAssociationIdentifier=i)),
    (1, "GraphQL API", lambda: [a["apiId"] for a in pages(c("appsync"), "list_graphql_apis", "graphqlApis") if a["name"].startswith(P)], lambda i: c("appsync").delete_graphql_api(apiId=i)),
    (2, "lattice resource", lambda: lattice_more("config"), lambda i: c("vpc-lattice").delete_resource_configuration(resourceConfigurationIdentifier=i)),
    (3, "lattice gateway", lambda: lattice_more("gateway"), lambda i: c("vpc-lattice").delete_resource_gateway(resourceGatewayIdentifier=i)),
    (3, "lattice proof", lambda: lattice_more("proof"), lambda i: c("vpc-lattice").delete_domain_verification(domainVerificationIdentifier=i)),
    (3, "trust store", named("elbv2", "describe_trust_stores", "TrustStores", "TrustStoreArn"), lambda a: c("elbv2").delete_trust_store(TrustStoreArn=a)),
    (1, "firewall", lambda: [x["FirewallArn"] for x in pages(nf(), "list_firewalls", "Firewalls") if x["FirewallName"].startswith(P)], firewall),
    (1, "VPN", ec2("describe_vpn_connections", "VpnConnections", "VpnConnectionId"), E("delete_vpn_connection", "VpnConnectionId")),
    (1, "NAT gateway", ec2("describe_nat_gateways", "NatGateways", "NatGatewayId"), E("delete_nat_gateway", "NatGatewayId")),
    (1, "endpoint", ec2("describe_vpc_endpoints", "VpcEndpoints", "VpcEndpointId"), lambda i: c("ec2").delete_vpc_endpoints(VpcEndpointIds=[i])),
    (1, "client VPN", ec2("describe_client_vpn_endpoints", "ClientVpnEndpoints", "ClientVpnEndpointId"), E("delete_client_vpn_endpoint", "ClientVpnEndpointId")),
    (1, "transit attachment", ec2("describe_transit_gateway_vpc_attachments", "TransitGatewayVpcAttachments", "TransitGatewayAttachmentId"), E("delete_transit_gateway_vpc_attachment", "TransitGatewayAttachmentId")),
    (1, "peering", ec2("describe_vpc_peering_connections", "VpcPeeringConnections", "VpcPeeringConnectionId"), E("delete_vpc_peering_connection", "VpcPeeringConnectionId")),
    (1, "accelerator", lambda: [a["AcceleratorArn"] for a in pages(c("globalaccelerator", WEST), "list_accelerators", "Accelerators") if a["Name"].startswith(P)], accelerator),
    (1, "name rule", *dns("list_resolver_rules", "ResolverRules", "", "")[:1], resolver_rule),
    (1, "query log", *dns("list_resolver_query_log_configs", "ResolverQueryLogConfigs", "", "")[:1], query_log),
    (1, "name firewall link", dns_group_links, lambda i: c("route53resolver").disassociate_firewall_rule_group(FirewallRuleGroupAssociationId=i)),
    (1, "namespace", named("servicediscovery", "list_namespaces", "Namespaces", "Id"), namespace),
    (1, "lattice link", lambda: lattice("links"), lattice_link),
    (1, "web ACL", wafs("list_web_acls", "WebACLs"), waf_gone("get_web_acl", "delete_web_acl", "WebACL")),
    (1, "detector", detectors, lambda i: c("guardduty", WEST).delete_detector(DetectorId=i)),
    (1, "REST API", named("apigateway", "get_rest_apis", "items", "id"), lambda i: c("apigateway").delete_rest_api(restApiId=i)),
    (1, "HTTP API", named("apigatewayv2", "get_apis", "Items", "ApiId"), lambda i: c("apigatewayv2").delete_api(ApiId=i)),
    (1, "user pool", named("cognito-idp", "list_user_pools", "UserPools", "Id", MaxResults=60), pool_gone),
    (1, "identity pool", lambda: [x["IdentityPoolId"] for x in pages(c("cognito-identity"), "list_identity_pools", "IdentityPools", MaxResults=60) if x["IdentityPoolName"].startswith(P)], lambda i: c("cognito-identity").delete_identity_pool(IdentityPoolId=i)),
    (1, "network path", ec2("describe_network_insights_paths", "NetworkInsightsPaths", "NetworkInsightsPathId"), E("delete_network_insights_path", "NetworkInsightsPathId")),
    (1, "mirror target", ec2("describe_traffic_mirror_targets", "TrafficMirrorTargets", "TrafficMirrorTargetId"), E("delete_traffic_mirror_target", "TrafficMirrorTargetId")),
    (1, "mirror filter", ec2("describe_traffic_mirror_filters", "TrafficMirrorFilters", "TrafficMirrorFilterId"), E("delete_traffic_mirror_filter", "TrafficMirrorFilterId")),
    (1, "health check", lambda: [h["Id"] for h in c("route53").list_health_checks()["HealthChecks"] if any(t["Key"] == "run" and t["Value"].startswith(P) for t in c("route53").list_tags_for_resource(ResourceType="healthcheck", ResourceId=h["Id"])["ResourceTagSet"]["Tags"])], lambda i: c("route53").delete_health_check(HealthCheckId=i)),
    (2, "firewall policy", named("network-firewall", "list_firewall_policies", "FirewallPolicies", "Arn"), lambda a: nf().delete_firewall_policy(FirewallPolicyArn=a)),
    (2, "TLS inspection", named("network-firewall", "list_tls_inspection_configurations", "TLSInspectionConfigurations", "Arn"), lambda a: nf().delete_tls_inspection_configuration(TLSInspectionConfigurationArn=a)),
    (2, "endpoint service", ec2("describe_vpc_endpoint_service_configurations", "ServiceConfigurations", "ServiceId"), pages_of_connections),
    (2, "zone", zones, zone),
    (2, "name endpoint", *dns("list_resolver_endpoints", "ResolverEndpoints", "delete_resolver_endpoint", "ResolverEndpointId")),
    (2, "name firewall", *dns("list_firewall_rule_groups", "FirewallRuleGroups", "", "")[:1], dns_group),
    (2, "lattice service", lambda: lattice("service"), service_gone),
    (2, "lattice network", lambda: lattice("network"), lambda i: c("vpc-lattice").delete_service_network(serviceNetworkIdentifier=i)),
    (2, "web rule group", wafs("list_rule_groups", "RuleGroups"), waf_gone("get_rule_group", "delete_rule_group", "RuleGroup")),
    (2, "usage plan", named("apigateway", "get_usage_plans", "items", "id"), lambda i: c("apigateway").delete_usage_plan(usagePlanId=i)),
    (2, "API key", named("apigateway", "get_api_keys", "items", "id"), lambda i: c("apigateway").delete_api_key(apiKey=i)),
    (2, "transit gateway", ec2("describe_transit_gateways", "TransitGateways", "TransitGatewayId"), E("delete_transit_gateway", "TransitGatewayId")),
    (2, "VPN gateway", ec2("describe_vpn_gateways", "VpnGateways", "VpnGatewayId"), vpn_gateway),
    (2, "customer gateway", ec2("describe_customer_gateways", "CustomerGateways", "CustomerGatewayId"), E("delete_customer_gateway", "CustomerGatewayId")),
    (2, "flow log", ec2("describe_flow_logs", "FlowLogs", "FlowLogId"), lambda i: c("ec2").delete_flow_logs(FlowLogIds=[i])),
    (2, "network card", ec2("describe_network_interfaces", "NetworkInterfaces", "NetworkInterfaceId"), E("delete_network_interface", "NetworkInterfaceId")),
    (2, "IPv6 gateway", ec2("describe_egress_only_internet_gateways", "EgressOnlyInternetGateways", "EgressOnlyInternetGatewayId"), E("delete_egress_only_internet_gateway", "EgressOnlyInternetGatewayId")),
    (3, "rule group", named("network-firewall", "list_rule_groups", "RuleGroups", "Arn", Scope="ACCOUNT"), lambda a: nf().delete_rule_group(RuleGroupArn=a)),
    (3, "name list", *dns("list_firewall_domain_lists", "FirewallDomainLists", "delete_firewall_domain_list", "FirewallDomainListId")),
    (3, "lattice targets", lambda: lattice("targets"), lambda i: c("vpc-lattice").delete_target_group(targetGroupIdentifier=i)),
    (3, "IP set", wafs("list_ip_sets", "IPSets"), waf_gone("get_ip_set", "delete_ip_set", "IPSet")),
    (3, "pattern set", wafs("list_regex_pattern_sets", "RegexPatternSets"), waf_gone("get_regex_pattern_set", "delete_regex_pattern_set", "RegexPatternSet")),
    (3, "network parts", lambda: [v["VpcId"] for v in pages(c("ec2"), "describe_vpcs", "Vpcs") if tag(v) and (len([a for a in c("ec2").describe_network_acls(Filters=[{"Name": "vpc-id", "Values": [v["VpcId"]]}])["NetworkAcls"]]) > 1 or v["DhcpOptionsId"] in [o["DhcpOptionsId"] for o in pages(c("ec2"), "describe_dhcp_options", "DhcpOptions") if tag(o)])], network_parts),
    (4, "address list", ec2("describe_managed_prefix_lists", "PrefixLists", "PrefixListId", dead=("delete-complete", "delete-in-progress")), E("delete_managed_prefix_list", "PrefixListId")),
    (4, "DHCP options", ec2("describe_dhcp_options", "DhcpOptions", "DhcpOptionsId"), E("delete_dhcp_options", "DhcpOptionsId")),
    (5, "IPAM", ec2("describe_ipams", "Ipams", "IpamId", dead=("delete-in-progress", "delete-complete")), ipam_gone),
]


def look():
    ARNS.clear()

    def one(k):
        try:
            return k, k[2]()
        except Exception as e:  # a kind that cannot be listed must be seen, never be silent
            print("CANNOT LIST", k[1], re.sub(r"\d{12}", "<account>", repr(e))[:200])
            return k, ["?"]
    with ThreadPoolExecutor(10) as pool:
        return [(k, x) for k, xs in pool.map(one, KINDS) for x in xs]


def remove(item):
    kind, x = item
    if x != "?":
        print("deleting", kind[1], re.sub(r"\d{12}", "<account>", x), flush=True)
        quiet(kind[3], x)


if __name__ == "__main__":
    for turn in range(60 if mode == "delete" else 0):
        left = look()
        if not left or all(x == "?" for _, x in left):
            break
        first = min(k[0] for k, x in left if x != "?")
        with ThreadPoolExecutor(8) as pool:
            list(pool.map(remove, [i for i in left if i[0][0] == first]))
        if first < max(k[0] for k, _ in left):  # the others may be free already
            with ThreadPoolExecutor(8) as pool:
                list(pool.map(remove, [i for i in left if i[0][0] == first + 1]))
        time.sleep(20)
    left = look()
    for k, x in left:
        print("left:", k[1], re.sub(r"\d{12}", "<account>", x))
    print(f"{P}: {len(left)} network things left in AWS")
    sys.exit(1 if left else 0)
