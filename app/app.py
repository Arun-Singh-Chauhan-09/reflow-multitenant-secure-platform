"""Tenant events API — one instance per tenant (silo model).

Each tenant runs its own copy of this service in its own namespace, with its
own encryption key mounted from a Kubernetes Secret (backed by a per-tenant
AWS KMS key in the cloud version). Events are encrypted before they are
stored, so a leaked store is useless without that tenant's key.

Only the standard library plus `cryptography` is used, so every line can be
read and explained. Storage is in memory on purpose: the point of this demo
is isolation, encryption and observability, not persistence.
"""

import json
import logging
import os
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from cryptography.fernet import Fernet, InvalidToken

TENANT_ID = os.environ.get("TENANT_ID", "local")
KEY_FILE = os.environ.get("KEY_FILE", "/var/run/tenant-key/key")
PORT = int(os.environ.get("PORT", "8080"))
MAX_EVENTS = int(os.environ.get("MAX_EVENTS", "10000"))
MAX_BODY_BYTES = 64 * 1024

# Latency buckets (seconds) for the Prometheus histogram.
BUCKETS = (0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0)

logging.basicConfig(
    level=logging.INFO,
    format='{"ts":"%(asctime)s","level":"%(levelname)s","tenant":"' + TENANT_ID + '","msg":%(message)s}',
)
log = logging.getLogger("tenant-events")


class Store:
    """Thread-safe, size-capped list of encrypted events."""

    def __init__(self, limit):
        self.limit = limit
        self.items = []
        self.lock = threading.Lock()

    def add(self, token):
        with self.lock:
            if len(self.items) >= self.limit:
                return False
            self.items.append(token)
            return True

    def all(self):
        with self.lock:
            return list(self.items)


class Metrics:
    """Minimal Prometheus text-format metrics, no client library needed."""

    def __init__(self):
        self.lock = threading.Lock()
        self.requests = {}  # (method, route, code) -> count
        self.bucket_counts = [0] * len(BUCKETS)
        self.duration_sum = 0.0
        self.duration_count = 0
        self.cross_tenant_denied = 0

    def observe(self, method, route, code, seconds):
        with self.lock:
            key = (method, route, str(code))
            self.requests[key] = self.requests.get(key, 0) + 1
            for i, bound in enumerate(BUCKETS):
                if seconds <= bound:
                    self.bucket_counts[i] += 1
            self.duration_sum += seconds
            self.duration_count += 1

    def deny_cross_tenant(self):
        with self.lock:
            self.cross_tenant_denied += 1

    def render(self, events_stored, key_loaded):
        t = f'tenant="{TENANT_ID}"'
        lines = [
            "# TYPE reflow_http_requests_total counter",
        ]
        with self.lock:
            for (method, route, code), n in sorted(self.requests.items()):
                lines.append(
                    f'reflow_http_requests_total{{{t},method="{method}",route="{route}",code="{code}"}} {n}'
                )
            lines.append("# TYPE reflow_http_request_duration_seconds histogram")
            for bound, n in zip(BUCKETS, self.bucket_counts):
                lines.append(f'reflow_http_request_duration_seconds_bucket{{{t},le="{bound}"}} {n}')
            lines.append(f'reflow_http_request_duration_seconds_bucket{{{t},le="+Inf"}} {self.duration_count}')
            lines.append(f"reflow_http_request_duration_seconds_sum{{{t}}} {self.duration_sum}")
            lines.append(f"reflow_http_request_duration_seconds_count{{{t}}} {self.duration_count}")
            lines.append("# TYPE reflow_cross_tenant_denied_total counter")
            lines.append(f"reflow_cross_tenant_denied_total{{{t}}} {self.cross_tenant_denied}")
        lines.append("# TYPE reflow_events_stored gauge")
        lines.append(f"reflow_events_stored{{{t}}} {events_stored}")
        lines.append("# TYPE reflow_tenant_key_loaded gauge")
        lines.append(f"reflow_tenant_key_loaded{{{t}}} {1 if key_loaded else 0}")
        return "\n".join(lines) + "\n"


def load_cipher(path=None):
    """Read the tenant key on every call, so a rotated or revoked key takes
    effect without a restart. Returns None if the key is missing or invalid."""
    try:
        with open(path or KEY_FILE, "rb") as f:
            return Fernet(f.read().strip())
    except (OSError, ValueError):
        return None


STORE = Store(MAX_EVENTS)
METRICS = Metrics()


class Handler(BaseHTTPRequestHandler):
    server_version = "tenant-events"
    sys_version = ""

    def log_message(self, fmt, *args):  # replace default stderr access log
        return

    # --- helpers -------------------------------------------------------
    def _send(self, code, body, content_type="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)
        return code

    def _tenant_ok(self):
        """Defence in depth: even if a request reaches the wrong namespace,
        the app refuses it unless the caller names this tenant."""
        caller = self.headers.get("X-Tenant-ID", "")
        if caller != TENANT_ID:
            METRICS.deny_cross_tenant()
            log.warning(json.dumps(f"cross-tenant request denied (caller={caller!r})"))
            return False
        return True

    def _timed(self, method, route, fn):
        start = time.perf_counter()
        code = fn()
        METRICS.observe(method, route, code, time.perf_counter() - start)

    # --- routes ----------------------------------------------------------
    def do_GET(self):
        if self.path == "/healthz":
            return self._send(200, {"status": "alive"})
        if self.path == "/readyz":
            if load_cipher() is None:
                return self._send(503, {"status": "tenant key unavailable"})
            return self._send(200, {"status": "ready"})
        if self.path == "/metrics":
            body = METRICS.render(len(STORE.all()), load_cipher() is not None)
            return self._send(200, body.encode(), "text/plain; version=0.0.4")
        if self.path == "/events":
            return self._timed("GET", "/events", self._list_events)
        return self._send(404, {"error": "not found"})

    def do_POST(self):
        if self.path == "/events":
            return self._timed("POST", "/events", self._add_event)
        return self._send(404, {"error": "not found"})

    def _add_event(self):
        if not self._tenant_ok():
            return self._send(403, {"error": "wrong tenant"})
        cipher = load_cipher()
        if cipher is None:
            return self._send(503, {"error": "tenant key unavailable"})
        length = int(self.headers.get("Content-Length", "0") or 0)
        if length <= 0 or length > MAX_BODY_BYTES:
            return self._send(413 if length > MAX_BODY_BYTES else 400, {"error": "bad body size"})
        try:
            event = json.loads(self.rfile.read(length))
        except json.JSONDecodeError:
            return self._send(400, {"error": "invalid json"})
        if not isinstance(event, dict) or "type" not in event:
            return self._send(422, {"error": "event needs a 'type'"})
        token = cipher.encrypt(json.dumps(event).encode())
        if not STORE.add(token):
            # 429, not 5xx: a tenant hitting its own limit is not a platform
            # failure, so it must not burn the availability SLO.
            return self._send(429, {"error": "tenant event limit reached"})
        return self._send(201, {"stored": True})

    def _list_events(self):
        if not self._tenant_ok():
            return self._send(403, {"error": "wrong tenant"})
        cipher = load_cipher()
        if cipher is None:
            return self._send(503, {"error": "tenant key unavailable"})
        events = []
        for token in STORE.all():
            try:
                events.append(json.loads(cipher.decrypt(token)))
            except InvalidToken:
                # Key was rotated without re-encrypting: never return garbage.
                return self._send(500, {"error": "event cannot be decrypted with current key"})
        return self._send(200, {"tenant": TENANT_ID, "events": events})


def main():
    server = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    log.info(json.dumps(f"listening on :{PORT}"))
    server.serve_forever()


if __name__ == "__main__":
    main()
