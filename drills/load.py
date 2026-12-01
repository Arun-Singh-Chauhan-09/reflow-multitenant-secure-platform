"""Tiny load generator (standard library only) for drill 04."""

import argparse
import json
import threading
import time
import urllib.error
import urllib.request
from collections import Counter


def worker(url, tenant, deadline, counts, lock):
    body = json.dumps({"type": "load.test"}).encode()
    while time.time() < deadline:
        req = urllib.request.Request(url, data=body, method="POST")
        req.add_header("X-Tenant-ID", tenant)
        req.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(req, timeout=5) as r:
                code = r.status
        except urllib.error.HTTPError as e:
            code = e.code
        except OSError:
            code = "error"
        with lock:
            counts[code] += 1


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--url", required=True)
    p.add_argument("--tenant", required=True)
    p.add_argument("--seconds", type=int, default=60)
    p.add_argument("--workers", type=int, default=8)
    a = p.parse_args()

    counts, lock = Counter(), threading.Lock()
    deadline = time.time() + a.seconds
    threads = [
        threading.Thread(target=worker, args=(a.url, a.tenant, deadline, counts, lock))
        for _ in range(a.workers)
    ]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    total = sum(counts.values())
    print(f"{total} requests in {a.seconds}s (~{total / a.seconds:.0f} rps): {dict(counts)}")


if __name__ == "__main__":
    main()
