"""Records the flows of network-services/ on real AWS, and then deletes what is left. An account may have 5 networks:
at most FREE of ours exist at the same time.

    python record_network.py <run, 8 characters> [flow ...]
"""
import subprocess, sys, threading, time
from pathlib import Path

LAB = Path(__file__).resolve().parent.parent
NETWORKS = {"firewall": 1, "firewall-parts": 0, "private-network": 1, "connected-networks": 2, "vpn": 1, "names": 1, "web-firewall": 1, "private-service": 2,
            "service-network": 1, "accelerator": 1, "addresses": 1, "rest-api": 0, "http-api": 0, "threats": 0, "more-network": 1, "sign-in": 0,
            "transit-more": 1, "private-service-by-hand": 1, "lattice": 1, "service-names": 1, "web-firewall-parts": 0, "endpoint-parts": 1, "transit-links": 2, "firewall-shared": 2, "associations": 1, "listener-rules": 1, "dns": 0, "dns-ways": 0, "log-folder": 2}
FREE = 4
run, flows = sys.argv[1], sys.argv[2:] or list(NETWORKS)
room, free = threading.Condition(), FREE


def one(flow):
    global free
    need = NETWORKS[flow.split(":")[0]]
    with room:
        room.wait_for(lambda: free >= need)
        free -= need
    subprocess.run([sys.executable, LAB / "fidelity/run.py", "real", *flow.split(":"), "--run", run])
    with room:
        free += need
        room.notify_all()


try:
    threads = [threading.Thread(target=one, args=(f,)) for f in flows]
    [t.start() for t in threads]
    [t.join() for t in threads]
finally:
    print(time.strftime("%H:%M:%S"), "cleaning", flush=True)
    for program in ("clean_network.py", "clean.py", "clean_network.py"):
        subprocess.run([sys.executable, LAB / "fidelity" / program, "delete", run])
