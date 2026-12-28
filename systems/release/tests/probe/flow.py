import boto3, json, sys
q, fn = json.load(sys.stdin), boto3.client("lambda")


def release(version):
    return fn.get_function_configuration(FunctionName=q["name"], Qualifier=version)["Environment"]["Variables"]["RELEASE"]


alias = fn.get_alias(FunctionName=q["name"], Name="live")
new = alias.get("RoutingConfig", {}).get("AdditionalVersionWeights") or {}
parts = [(1 - sum(new.values()), alias["FunctionVersion"])] + [(w, v) for v, w in new.items()]
print(json.dumps({"live": ", ".join(f"{w:.0%} {release(v)}" for w, v in parts)}))
