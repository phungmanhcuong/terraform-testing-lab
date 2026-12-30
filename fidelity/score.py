"""Replays recordings on a simulator and prints how many values are the same as on real AWS.

    python score.py plain|like-aws <set of recordings, or folder> [flow ...] [--all] [--table file.csv]
"""
import argparse, gzip, json, os, re, subprocess, sys, tempfile, time, urllib.request
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import replay
from replay import GOOD, Replay

LAB = HERE.parent
BRANCH = Path(os.environ.get("SIMULATOR", LAB / "simulator"))  # another version of the corrections, for first-look numbers
SERVER = {"plain": [LAB / "work/sim/bin/moto_server"], "like-aws": [LAB / "work/sim/bin/python", BRANCH / "server.py"]}


def load(path):
    lines = (gzip.open(path, "rt") if str(path).endswith(".gz") else open(path)).read().splitlines()
    head = json.loads(lines[0])
    return head, [json.loads(x) for x in lines[1:]]


def start(kind):
    import socket
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    env = {**os.environ, "MOTO_ACCOUNT_ID": "111122223333", "AWS_DEFAULT_REGION": "us-east-1"}
    p = subprocess.Popen([*SERVER[kind], "-H", "127.0.0.1", "-p", str(port)], stdout=subprocess.DEVNULL, stderr=(log := tempfile.TemporaryFile("w+")), env=env)
    p.log = log
    for _ in range(300):
        try:
            socket.create_connection(("127.0.0.1", port), 1).close()
            break
        except OSError:
            time.sleep(0.1)
    address = f"http://127.0.0.1:{port}"
    urllib.request.urlopen(address + "/moto-api/config", b'{"stepfunctions": {"execute_state_machine": true}}').close()  # the same start for both
    return p, address


def run(kind, path):
    """One recording on a new simulator: its head, all compared values, all requests with their values, and what was skipped."""
    head, records = load(path)
    server, address = start(kind)
    try:
        r = Replay(address)
        calls = [(rec, rows) for rec, rows in r.flow(records)]
    finally:
        server.terminate()
        server.wait()
        server.log.seek(0)
        text = server.log.read()
        if kind == "like-aws" and "the correction of" in text:  # a mistake in simulator/, not a difference
            print("\n".join(sorted(set(re.findall(r"^(?:\w+\.)*\w*(?:Error|Exception|Iteration)\b.*\nthe correction of .*", text, re.M)))), file=sys.stderr)
    return head, r.rows, calls, r.skipped


def recordings(name, only=()):
    folder = HERE / "recordings" / name
    return [p for p in sorted(folder.glob("*.jsonl.gz")) if not only or any(p.name.startswith(o) for o in only)]


if __name__ == "__main__":
    a = argparse.ArgumentParser()
    a.add_argument("kind", choices=SERVER)
    a.add_argument("set")
    a.add_argument("flows", nargs="*")
    a.add_argument("--all", action="store_true", help="print every difference")
    a.add_argument("--brief", action="store_true", help="one line for each operation")
    a.add_argument("--table")
    o = a.parse_args()
    paths = recordings(o.set, o.flows)
    if not paths:
        sys.exit(f"no recordings in {o.set}")
    with ThreadPoolExecutor(8) as pool:
        done = list(pool.map(lambda p: (p, *run(o.kind, p)), paths))
    total, services, calls_ok, calls_all, why = Counter(), defaultdict(Counter), 0, 0, defaultdict(list)
    lines = ["flow,values,equal,same_form,different,percent,requests,requests_all_equal,skipped"]
    for path, head, rows, calls, skipped in done:
        n = Counter("equal" if r[4] == "equal" else "form" if r[4] in GOOD else "bad" for r in rows)
        good = sum(all(x[4] in GOOD for x in rs) for _, rs in calls)
        lines.append(f"{path.name[:-9]},{sum(n.values())},{n['equal']},{n['form']},{n['bad']},{100 * (1 - n['bad'] / max(1, sum(n.values()))):.1f},{len(calls)},{good},{sum(skipped.values())}")
        total += n
        calls_ok, calls_all = calls_ok + good, calls_all + len(calls)
        for op, p, real, sim, how in rows:
            services[op.split(":")[0]]["good" if how in GOOD else "bad"] += 1
            if how not in GOOD:
                why[op, ".".join("*" if isinstance(x, int) else str(x) for x in p), how].append((real, sim))
    print("\n".join(lines))
    if o.table:
        Path(o.table).write_text("\n".join(lines) + "\n")
    print("\nby service: " + ", ".join(f"{s} {100 * c['good'] / sum(c.values()):.1f}% of {sum(c.values())}" for s, c in sorted(services.items())))
    print(f"\n{o.kind}: {100 * (1 - total['bad'] / max(1, sum(total.values()))):.2f}% of {sum(total.values())} values are the same, {calls_ok} of {calls_all} requests in every value\n")
    if o.brief:
        ops = defaultdict(list)
        for (op, p, how), xs in sorted(why.items()):
            sign = {"missing in the simulator": "-", "only in the simulator": "+", "different": "!", "another form": "~"}.get(how, "?")
            short = lambda v: "" if v is None else str(v)[:46]
            ops[op].append(f"{sign}{p}" + {"-": f"={short(xs[0][0])}", "+": f"={short(xs[0][1])}"}.get(sign, f"[{short(xs[0][0])}|{short(xs[0][1])}]"))
        for op, fields in sorted(ops.items()):
            print(f"{op}: " + "  ".join(fields))
        sys.exit()
    for (op, p, how), xs in sorted(why.items(), key=lambda x: -len(x[1]))[: None if o.all else 60]:
        print(f"{len(xs):4} {op} {p}: {how} | real {str(xs[0][0])[:110]!r} | simulated {str(xs[0][1])[:110]!r}")
