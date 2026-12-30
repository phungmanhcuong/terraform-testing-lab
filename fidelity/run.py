"""Runs a test of this lab, unchanged except for names, on real AWS or on the simulator, and records every request.

    python run.py real|plain|like-aws <flow> [fault] [--run <8 characters>]

plain: moto as it is. like-aws: moto with the corrections of simulator/. See README.md.
"""
import argparse, atexit, json, os, re, secrets, shutil, signal, socket, subprocess, sys, time
from pathlib import Path

LAB = Path(__file__).resolve().parent.parent
WORK = LAB / "work"
PYTHON = WORK / "sim/bin/python"
FLOWS = {  # flow: (folder, short name, names in the test files that become the name of this run)
    "fan-out": ("scenarios", "fo", {'"orders"': '"{p}"'}),
    "upgrade": ("scenarios", "up", {'"shop"': '"{p}"', '"shop-': '"{p}-'}),
    "network": ("scenarios", "nw", {'"shop"': '"{p}"'}),
    "access": ("scenarios", "ac", {'"shop"': '"{p}"', '"shop-': '"{p}-'}),
    "two-regions": ("scenarios", "tr", {'"shop-files"': '"{p}"'}),
    "order-events": ("systems", "oe", {'"shop"': '"{p}"'}),
    "file-intake": ("systems", "fi", {'"shop-files"': '"{p}"'}),
    "order-saga": ("systems", "os", {'"shop"': '"{p}"', '"shop-': '"{p}-'}),
    "ordered-payments": ("systems", "op", {'"payments"': '"{p}"'}),
    "tenants": ("systems", "te", {'"shop"': '"{p}"'}),
    "release": ("systems", "re", {'"shop-api"': '"{p}"', "role/shop-api": "role/{p}"}),
    "web-platform": ("systems", "wp", {'"shop"': '"{p}"', "table shop-": "table {p}-", '"shop-': '"{p}-'}),
    "ec2": ("top-services", "ec", {'"shop"': '"{p}"', '"shop-server"': '"{p}-server"', 'name   = "balancer"': 'name   = "{p}-balancer"'}),
    "kms": ("top-services", "km", {'"shop-data"': '"{p}"', '"/probe/text"': '"/{p}/text"', '"shop-data-': '"{p}-'}),
    "cloudtrail": ("top-services", "ct", {'"shop-trail"': '"{p}"', "shop-trail-watched": "{p}-watched"}),
    "cloudfront": ("top-services", "cf", {'"shop-site"': '"{p}"', '"shop-site-': '"{p}-'}),
    "firewall": ("network-services", "fw", {'"shop"': '"{p}"'}),
    "firewall-parts": ("network-services", "fp", {'"shop"': '"{p}"'}),
    "private-network": ("network-services", "pn", {'"shop"': '"{p}"'}),
    "connected-networks": ("network-services", "cn", {'"shop"': '"{p}"'}),
    "vpn": ("network-services", "vp", {'"shop"': '"{p}"'}),
    "names": ("network-services", "na", {'"shop"': '"{p}"'}),
    "web-firewall": ("network-services", "wf", {'"shop"': '"{p}"'}),
    "private-service": ("network-services", "ps", {'"shop"': '"{p}"'}),
    "service-network": ("network-services", "sn", {'"shop"': '"{p}"'}),
    "accelerator": ("network-services", "ga", {'"shop"': '"{p}"'}),
    "addresses": ("network-services", "ip", {'"shop"': '"{p}"'}),
    "rest-api": ("network-services", "ra", {'"shop"': '"{p}"'}),
    "http-api": ("network-services", "ha", {'"shop"': '"{p}"'}),
    "threats": ("network-services", "gd", {'"shop"': '"{p}"'}),
    "more-network": ("network-services", "mn", {'"shop"': '"{p}"'}),
    "transit-more": ("network-services", "x1", {'"shop"': '"{p}"'}),
    "private-service-by-hand": ("network-services", "x2", {'"shop"': '"{p}"'}),
    "lattice": ("network-services", "x3", {'"shop"': '"{p}"'}),
    "service-names": ("network-services", "x4", {'"shop"': '"{p}"'}),
    "web-firewall-parts": ("network-services", "x5", {'"shop"': '"{p}"'}),
    "endpoint-parts": ("network-services", "x6", {'"shop"': '"{p}"'}),
    "transit-links": ("network-services", "x7", {'"shop"': '"{p}"'}),
    "firewall-shared": ("network-services", "x8", {'"shop"': '"{p}"'}),
    "associations": ("network-services", "x9", {'"shop"': '"{p}"'}),
    "listener-rules": ("network-services", "y1", {'"shop"': '"{p}"'}),
    "dns": ("network-services", "y2", {'"shop"': '"{p}"'}),
    "dns-ways": ("network-services", "y3", {'"shop"': '"{p}"'}),
    "log-folder": ("network-services", "y4", {'"shop"': '"{p}"'}),
    "sign-in": ("network-services", "si", {'"shop"': '"{p}"'}),
}
REGION = "us-east-1"


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def wait_for(port):
    for _ in range(200):
        try:
            return socket.create_connection(("127.0.0.1", port), 1).close()
        except OSError:
            time.sleep(0.1)
    sys.exit(f"nothing answers on port {port}")


def stop(process, how):
    """The whole group, if macOS or Linux still allows it, and always the process itself."""
    try:
        os.killpg(process.pid, how)
    except (PermissionError, ProcessLookupError):
        pass
    if process.poll() is None:
        process.send_signal(how)


def prepare(folder, flow, fault, name, account, key):
    where, _, names = FLOWS[flow]
    source = LAB / where / flow
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    shutil.copy(source / "main.tf", folder)
    shutil.copytree(source / "tests", folder / "tests", ignore=shutil.ignore_patterns("mocked.*", "offline.*", "__pycache__"))
    if fault:
        patch = next(source.glob(f"faults/{fault}-*.patch" if fault.isdigit() else f"faults/{fault}*.patch"))
        subprocess.run(["patch", "-s", folder / "main.tf", patch], check=True)
        fault = patch.stem
    extra = LAB / "fidelity/changes" / f"{flow}.patch"  # what cannot be made on real AWS here, see README.md
    if extra.exists():
        subprocess.run(["patch", "-s", "-p1", "-d", folder, "-i", extra], check=True)
    tags = f'  default_tags {{\n    tags = {{ purpose = "terraform-testing-lab", run = "{name}" }}\n  }}\n'
    for f in [*folder.rglob("*.hcl"), *folder.rglob("*.tf"), *folder.rglob("*.py"), *folder.rglob("*.sh")]:
        text = f.read_text()
        for a, b in names.items():
            text = text.replace(a, b.format(p=name)) if f.parent != folder else text
        text = text.replace("eu-west-1", REGION).replace("eu-central-1", "us-west-2")
        text = text.replace("111122223333", account).replace("123456789012", account).replace('"fake"', f'"{key}"')
        text = re.sub(r'(provider "aws" \{\n)', lambda m: m[1] + tags, text)
        f.write_text(text)
    base = WORK / "fidelity/ready" / flow  # the providers, downloaded once
    if not (base / "ready").exists():  # one at a time: two downloads into the same cache break each other
        shutil.copytree(source, base, dirs_exist_ok=True)
        cache = WORK / "fidelity/plugins-aws"  # an own one: a program that is replaced while it runs, breaks
        cache.mkdir(parents=True, exist_ok=True)
        subprocess.run([LAB / "bin/terraform", "init", "-input=false", "-no-color"], cwd=base, check=True, stdout=open(folder / "init.txt", "w"),
                       env={**os.environ, "TF_PLUGIN_CACHE_DIR": str(cache), "TF_PLUGIN_CACHE_MAY_BREAK_DEPENDENCY_LOCK_FILE": "1", "CHECKPOINT_DISABLE": "1"})
        (base / "ready").touch()
    (folder / ".terraform").symlink_to(base / ".terraform")
    shutil.copy(base / ".terraform.lock.hcl", folder)
    return fault


def main():
    a = argparse.ArgumentParser()
    a.add_argument("target", choices=["real", "plain", "like-aws"])
    a.add_argument("flow", choices=FLOWS)
    a.add_argument("fault", nargs="?")
    a.add_argument("--run", default=None)
    a.add_argument("--limit", type=int, default=0)
    o = a.parse_args()
    o.limit = o.limit or (2400 if o.target == "real" else 150)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(1))  # so that the helpers are stopped too
    real, key = o.target == "real", "KEY" + secrets.token_hex(12).upper()
    run = o.run or secrets.token_hex(4)
    name = f"tftest-{run}-{FLOWS[o.flow][1]}" + (o.fault.split("-")[0] if o.fault else "")
    account = "111122223333"
    if real:
        account = subprocess.run(["aws", "sts", "get-caller-identity", "--query", "Account", "--output", "text"],
                                 capture_output=True, text=True, check=True).stdout.strip()
        import hashlib
        if hashlib.sha256(account.encode()).hexdigest()[:8] != (LAB / ".expected-account").read_text().strip():
            sys.exit("not the expected AWS account: stopped")
    folder = WORK / "fidelity" / (o.target + os.environ.get("SET", "")) / f"{o.flow}-{(o.fault or '0-good').split('.')[0]}"
    fault = prepare(folder, o.flow, o.fault, name, account, key)
    log, started, port = folder / "requests.jsonl", [], free_port()
    atexit.register(lambda: [p.terminate() for p in started])
    env = {**os.environ, "PROXY_KEY": key}
    command = [PYTHON, LAB / "fidelity/proxy.py", str(port), log]
    if not real:
        sim = free_port()
        server = [PYTHON, LAB / "simulator/server.py"] if o.target == "like-aws" else [WORK / "sim/bin/moto_server"]
        started.append(subprocess.Popen([*server, "-H", "127.0.0.1", "-p", str(sim)], stdout=open(folder / "sim.log", "w"),
                                        stderr=subprocess.STDOUT, env={**env, "MOTO_ACCOUNT_ID": account}))
        wait_for(sim)
        command.append(f"http://127.0.0.1:{sim}")
    started.append(subprocess.Popen(command, env=env, stderr=open(folder / "proxy.log", "w")))
    wait_for(port)
    env = {k: v for k, v in os.environ.items() if not k.startswith("AWS_")}
    env.update(AWS_ENDPOINT_URL=f"http://localhost:{port}", AWS_ACCESS_KEY_ID=key, AWS_SECRET_ACCESS_KEY="none", AWS_REGION=REGION,
               AWS_DEFAULT_REGION=REGION, AWS_EC2_METADATA_DISABLED="true", AWS_CONFIG_FILE="/dev/null", AWS_PAGER="",
               AWS_SHARED_CREDENTIALS_FILE="/dev/null", TF_IN_AUTOMATION="1", CHECKPOINT_DISABLE="1", PATH=f"{WORK}/sim/bin:{env['PATH']}")
    if real:
        env["ASK_REAL_AWS"] = "1"  # the probes wait for messages and servers
    out, begin = folder / "test.txt", time.time()
    test = subprocess.Popen([LAB / "bin/terraform", "test", "-no-color", "-filter=tests/simulated.tftest.hcl"], cwd=folder, env=env,
                            stdout=open(out, "w"), stderr=subprocess.STDOUT, start_new_session=True)
    stuck, runs = False, len(re.findall(r'^run "', (folder / "tests/simulated.tftest.hcl").read_text(), re.M))
    while test.poll() is None:
        time.sleep(0.3)
        if not real and len(re.findall(r'^  run ".*\.\.\. (?:pass|fail|skip)', out.read_text(), re.M)) == runs:  # no clean-up: the simulator is thrown away
            stop(test, signal.SIGKILL)
            test.wait()
        elif time.time() - begin > o.limit:
            stuck = True
            stop(test, signal.SIGINT if real else signal.SIGKILL)
            time.sleep(60 if real else 1)
            break
    text = out.read_text()
    verdict = "stuck" if stuck else "caught" if re.search(r'"\.\.\. fail', text) else "pass" if re.search(r'"\.\.\. pass', text) else "BROKEN"
    (folder / "verdict.json").write_text(json.dumps({"flow": o.flow, "fault": fault or "0-good", "target": o.target, "verdict": verdict,
                                                     "seconds": round(time.time() - begin), "name": name, "account": account}))
    print(f"{o.target}|{o.flow}|{fault or '0-good'}|{verdict}|{time.time() - begin:.0f} s")
    for m in re.findall(r"\nError: .*(?:\n.*){0,14}", text)[:3]:
        print("   ", " ".join(m.split())[:420].replace(account, "<account>"))


main()
