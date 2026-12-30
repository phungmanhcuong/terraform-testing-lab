"""Is the simulator like real AWS? No AWS login is needed: the answers of real AWS are in recordings/.

    ./run-fidelity.sh        all tests, about one minute

- Every recorded request is sent to the simulator again, and every value of the answer is compared.
- seen and refused: recordings that were used to correct the simulator. held-back-a, -b and -c: recordings that were scored once
  before anybody looked at them. That first score is in ../results/fidelity/.
- The tests of the tests are at the end: a wrong answer must be found, and the simulator without corrections must fail.
"""
import copy, gzip, json, re, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pytest

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import replay, score

LIMIT = 99.0  # percent of all values
SETS = [s for s in ("seen", "refused", "held-back-a", "held-back-b", "held-back-c") if (HERE / "recordings" / s).exists()]
ALL = [(s, p) for s in SETS for p in score.recordings(s)]
name = lambda x: x if isinstance(x, str) else x.name.split(".")[0]
DONE = {}
PLAIN = [p for p in score.recordings("seen", ("order-events", "release", "kms", "access"))]


def percent(rows):
    return 100 * sum(r[4] in replay.GOOD for r in rows) / len(rows)


def show(rows, n=12):
    return "\n".join(f"{r[0]} {'.'.join(map(str, r[1]))}: {r[4]}\n    real AWS:  {str(r[2])[:160]}\n    simulator: {str(r[3])[:160]}" for r in [r for r in rows if r[4] not in replay.GOOD][:n])


def played(path, kind="like-aws"):
    """All recordings are played side by side before the first test."""
    if not DONE:
        jobs = [(p, "like-aws") for _, p in ALL] + [(p, "plain") for p in PLAIN]
        with ThreadPoolExecutor(6) as pool:
            DONE.update(zip(jobs, pool.map(lambda j: score.run(j[1], j[0]), jobs)))
    return DONE[path, kind]


# -- like real AWS
@pytest.mark.parametrize("group,path", ALL, ids=name)
def test_every_recording(group, path, record_property):
    head, rows, calls, skipped = played(path)
    record_property("percent", round(percent(rows), 2))
    assert len(rows) >= 9, "almost nothing was compared"
    assert percent(rows) >= 95, f"{percent(rows):.2f}% of {len(rows)} values are the same\n{show(rows)}"


@pytest.mark.parametrize("group,path", ALL, ids=name)
def test_accepted_and_refused_like_aws(group, path):
    """The most important value: does AWS accept the request, and if not, with which error code?"""
    head, rows, calls, _ = played(path)
    wrong = [r for r in rows if r[1] in (("HTTP status",), ("Error", "Code")) and r[4] not in replay.GOOD]
    assert not wrong, show(wrong)


@pytest.mark.parametrize("group", SETS)
def test_at_least_99_percent(group):
    rows = [r for g, p in ALL if g == group for r in played(p)[1]]
    assert percent(rows) >= LIMIT, f"{percent(rows):.2f}% of {len(rows)} values are the same\n{show(rows, 30)}"


# -- the tests of the tests
def changed(value):
    return (not value) if isinstance(value, bool) else value + 1 if isinstance(value, (int, float)) else value + "-changed" if isinstance(value, str) else None


def spots(value, path=()):
    items = value.items() if isinstance(value, dict) else enumerate(value) if isinstance(value, list) else ()
    for k, v in items:
        if isinstance(v, (dict, list)):
            yield from spots(v, path + (k,))
        elif isinstance(v, (str, int, float, bool)) and not str(k).startswith("$"):
            yield path + (k,), v


@pytest.mark.parametrize("flow", ["order-events", "release", "network"])
def test_a_wrong_answer_is_found(flow):
    """One value in every tenth answer of the recording is changed. The comparison must notice each of them."""
    head, records = score.load(HERE / f"recordings/seen/{flow}-0-good.jsonl.gz")
    plan = [r for r, why in replay.plan(records) if not why]
    records, wanted = copy.deepcopy(plan), set()
    for n, r in enumerate(records):
        found = [(p, v) for p, v in spots(r["answer"]) if p[-1] not in replay.OPAQUE and not replay.TIME.search(str(p[-1])) and str(p[-1]) != "ReceiptHandle" and not (isinstance(v, str) and v[:1] in "{[%")]
        if n % 10 == 0 and r["status"] < 300 and found and replay.operation(r)[1] != "ReceiveMessage" and replay.operation(r)[1].startswith(("Describe", "Get", "List")):
            path, value = found[n % len(found)]
            place = r["answer"]
            for k in path[:-1]:
                place = place[k]
            place[path[-1]] = changed(value)
            wanted.add(n)
    server, address = score.start("like-aws")
    try:
        player = replay.Replay(address)
        noticed = {n for n, r in enumerate(records) if any(x[4] not in replay.GOOD for x in player.one(r))}
    finally:
        server.terminate()
        server.wait()
    assert len(wanted) >= 3 and wanted <= noticed, f"not noticed: {wanted - noticed}"


def test_the_simulator_without_corrections_fails():
    """If plain moto passed too, these tests would show nothing."""
    rows = [r for p in PLAIN for r in played(p, "plain")[1]]
    assert percent(rows) < 95


def test_what_is_left_out_is_little():
    """Answers that are not compared: AWS was busy, the same question again, or an answer of a moment such as 'creating'."""
    compared = left_out = 0
    for group, path in ALL:
        head, rows, calls, skipped = played(path)
        assert set(skipped) <= {"AWS was busy", "asked again, same answer", "answer of a moment"}
        compared, left_out = compared + len(calls), left_out + sum(skipped.values())
    assert compared > left_out, f"{compared} answers compared, {left_out} not"


def test_nothing_private_is_in_the_recordings():
    for group, path in ALL:
        text = gzip.open(path, "rt").read()
        accounts = set(re.findall(r"arn:aws:[a-z0-9-]*:[a-z0-9-]*:(\d{12}):", text)) - {"111122223333", "444455556666"}
        assert not accounts, f"{path.name}: another account number"
        assert not re.search(r"X-Amz-Signature|X-Amz-Security-Token|LS0tLS1CRUdJTiBQUklWQVRF|LS0tLS1CRUdJTiBSU0Eg", text), f"{path.name}: a signed link or a private key"
        assert set(re.findall(r'sourceIPAddress\\*": ?\\*"([^"\\]+)', text)) <= {"203.0.113.7"}, f"{path.name}: an address"


# -- the same verdict: is a fault found on the simulator exactly when it is found on real AWS?
def test_same_verdict_for_every_fault():
    """results/fidelity/verdicts.csv holds what the test of the lab said on real AWS, results/*.csv what it says on the simulator."""
    import csv
    results, now = HERE.parent / "results", {}
    for part in ("scenarios", "systems", "top-services"):
        for r in csv.DictReader(open(results / f"{part}.csv")):
            now[r["scenario"], r["module"]] = {"pass": "pass", "CAUGHT": "caught", "STUCK": "caught"}.get(r["simulated_aws"], "not run")
    real = {(r["flow"], r["fault"]): r["real_aws"] for r in csv.DictReader(open(results / "fidelity/verdicts.csv"))}
    assert len(real) >= 150
    assert not [(k, "real AWS: " + v, "simulator: " + now[k]) for k, v in real.items() if now[k] != v]
